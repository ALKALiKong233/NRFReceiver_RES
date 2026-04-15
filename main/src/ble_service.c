#include "ble_service.h"
#include "esp_log.h"
#include "nvs_config_manager.h"
#include "esp_system.h"
#include <string.h>

#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "host/ble_hs.h"
#include "host/util/util.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"

// cJSON for parsing settings sent via BLE
#include "cJSON.h"

static const char *TAG = "BLE_SVC";

// NRF Data Service UUID: 0x1234
static const ble_uuid16_t nrf_data_svc_uuid = BLE_UUID16_INIT(0x1234);

// NRF Data Notify Characteristic: 0x5678 (Read, Notify)
static const ble_uuid16_t nrf_data_chr_uuid = BLE_UUID16_INIT(0x5678);
static uint16_t nrf_data_chr_val_handle;

// Config Service UUID: 0xABCD
static const ble_uuid16_t config_svc_uuid = BLE_UUID16_INIT(0xABCD);

// Config Write Characteristic: 0xEF01 (Write)
static const ble_uuid16_t config_chr_uuid = BLE_UUID16_INIT(0xEF01);

static bool is_ble_connected = false;
static uint16_t conn_handle;

static int gatt_svr_chr_access(uint16_t conn_handle, uint16_t attr_handle,
                               struct ble_gatt_access_ctxt *ctxt,
                               void *arg);

static const struct ble_gatt_svc_def gatt_svr_svcs[] = {
    {
        // Service: NRF Data
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &nrf_data_svc_uuid.u,
        .characteristics = (struct ble_gatt_chr_def[]) {
            {
                // Characteristic: Data Notification
                .uuid = &nrf_data_chr_uuid.u,
                .access_cb = gatt_svr_chr_access,
                .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY,
                .val_handle = &nrf_data_chr_val_handle,
            }, {
                0, /* No more characteristics in this service */
            }
        },
    },
    {
        // Service: App Config
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &config_svc_uuid.u,
        .characteristics = (struct ble_gatt_chr_def[]) {
            {
                // Characteristic: Write Config (JSON format)
                .uuid = &config_chr_uuid.u,
                .access_cb = gatt_svr_chr_access,
                .flags = BLE_GATT_CHR_F_WRITE,
            }, {
                0,
            }
        },
    },
    {
        0, /* No more services */
    },
};

static void print_conn_desc(struct ble_gap_conn_desc *desc) {
    ESP_LOGI(TAG, "handle=%d our_ota_addr_type=%d our_ota_addr=%02x:%02x:%02x:%02x:%02x:%02x",
             desc->conn_handle, desc->our_ota_addr.type,
             desc->our_ota_addr.val[5], desc->our_ota_addr.val[4], desc->our_ota_addr.val[3],
             desc->our_ota_addr.val[2], desc->our_ota_addr.val[1], desc->our_ota_addr.val[0]);
}

static int bleprph_gap_event(struct ble_gap_event *event, void *arg); // 前向声明

// 仅重启 BLE 广播，不重复创建 NimBLE host task。
// ble_peripheral_init() 只应在 app_main 中调用一次。
static void bleprph_start_advertise(void) {
    struct ble_gap_adv_params adv_params;
    memset(&adv_params, 0, sizeof adv_params);
    adv_params.conn_mode = BLE_GAP_CONN_MODE_UND;
    adv_params.disc_mode = BLE_GAP_DISC_MODE_GEN;
    int rc = ble_gap_adv_start(BLE_OWN_ADDR_PUBLIC, NULL, BLE_HS_FOREVER,
                               &adv_params, bleprph_gap_event, NULL);
    if (rc != 0 && rc != BLE_HS_EALREADY) {
        ESP_LOGE(TAG, "error restarting adv; rc=%d", rc);
    }
}

static int bleprph_gap_event(struct ble_gap_event *event, void *arg) {
    struct ble_gap_conn_desc desc;
    int rc;

    switch (event->type) {
    case BLE_GAP_EVENT_CONNECT:
        ESP_LOGI(TAG, "connection %s; status=%d",
                 event->connect.status == 0 ? "established" : "failed",
                 event->connect.status);
        if (event->connect.status == 0) {
            rc = ble_gap_conn_find(event->connect.conn_handle, &desc);
            assert(rc == 0);
            print_conn_desc(&desc);
            is_ble_connected = true;
            conn_handle = event->connect.conn_handle;
        } else {
            bleprph_start_advertise();
        }
        return 0;

    case BLE_GAP_EVENT_DISCONNECT:
        ESP_LOGI(TAG, "disconnect; reason=%d", event->disconnect.reason);
        is_ble_connected = false;
        bleprph_start_advertise();
        return 0;
        
    case BLE_GAP_EVENT_SUBSCRIBE:
        ESP_LOGI(TAG, "subscribe event; conn_handle=%d attr_handle=%d "
                      "reason=%d prevn=%d curn=%d previ=%d curi=%d",
                 event->subscribe.conn_handle,
                 event->subscribe.attr_handle,
                 event->subscribe.reason,
                 event->subscribe.prev_notify,
                 event->subscribe.cur_notify,
                 event->subscribe.prev_indicate,
                 event->subscribe.cur_indicate);
        return 0;
    }

    return 0;
}

// Task that delays briefly and then restarts the chip.
// Spawned from within the GATT callback so the ATT Write Response can be
// sent before the reboot happens.
static void deferred_restart_task(void *arg) {
    vTaskDelay(pdMS_TO_TICKS(500));
    esp_restart();
}

// Config string processing
static void process_config_write(const uint8_t* data, uint16_t len) {
    // Parse incoming JSON config payload
    // Expected ex: {"ssid":"...","pw":"...","mqtt":"...","mac":[231,231,231,231,231]}
    char* json_str = malloc(len + 1);
    if (!json_str) return;
    memcpy(json_str, data, len);
    json_str[len] = '\0';
    
    ESP_LOGI(TAG, "Received BLE Config Write: %s", json_str);

    cJSON *root = cJSON_Parse(json_str);
    free(json_str);

    if (root == NULL) {
        ESP_LOGE(TAG, "Failed to parse JSON config from BLE.");
        return;
    }

    AppConfig new_cfg;
    memcpy(&new_cfg, &g_app_config, sizeof(AppConfig)); // Start with defaults/existing

    cJSON *ssid = cJSON_GetObjectItem(root, "ssid");
    if (cJSON_IsString(ssid) && (ssid->valuestring != NULL)) {
        strncpy(new_cfg.wifi_ssid, ssid->valuestring, sizeof(new_cfg.wifi_ssid) - 1);
    }

    cJSON *pw = cJSON_GetObjectItem(root, "pw");
    if (cJSON_IsString(pw) && (pw->valuestring != NULL)) {
        strncpy(new_cfg.wifi_pw, pw->valuestring, sizeof(new_cfg.wifi_pw) - 1);
    }

    cJSON *mqtt = cJSON_GetObjectItem(root, "mqtt");
    if (cJSON_IsString(mqtt) && (mqtt->valuestring != NULL)) {
        strncpy(new_cfg.mqtt_uri, mqtt->valuestring, sizeof(new_cfg.mqtt_uri) - 1);
    }
    
    cJSON *mac = cJSON_GetObjectItem(root, "mac");
    if (cJSON_IsArray(mac) && cJSON_GetArraySize(mac) == 5) {
        for (int i=0; i<5; i++) {
            cJSON *b = cJSON_GetArrayItem(mac, i);
            if (cJSON_IsNumber(b)) {
                new_cfg.nrf_rx_addr[i] = (uint8_t)b->valueint;
            }
        }
    }

    cJSON *mqtt_enabled = cJSON_GetObjectItem(root, "mqtt_enabled");
    if (cJSON_IsBool(mqtt_enabled)) {
        new_cfg.mqtt_enabled = cJSON_IsTrue(mqtt_enabled) ? 1 : 0;
    }

    cJSON_Delete(root);

    // Save and schedule a deferred restart so NimBLE can send the
    // ATT Write Response before the chip reboots.
    ESP_LOGI(TAG, "Saving new configuration to NVS...");
    config_manager_save(&new_cfg);
    ESP_LOGI(TAG, "Rebooting in 500 ms...");
    xTaskCreate(deferred_restart_task, "ble_rst", 1024, NULL, 5, NULL);
}

static int gatt_svr_chr_access(uint16_t conn_handle, uint16_t attr_handle,
                               struct ble_gatt_access_ctxt *ctxt,
                               void *arg)
{
    if (ctxt->op == BLE_GATT_ACCESS_OP_WRITE_CHR) {
        if (ble_uuid_cmp(ctxt->chr->uuid, &config_chr_uuid.u) == 0) {
            uint16_t len = OS_MBUF_PKTLEN(ctxt->om);
            uint8_t buf[512]; // reasonable max for BLE write
            if (len > sizeof(buf)) len = sizeof(buf);
            os_mbuf_copydata(ctxt->om, 0, len, buf);
            
            process_config_write(buf, len);
            return 0;
        }
    }
    return 0;
}

static void bleprph_on_sync(void) {
    int rc;
    ble_addr_t addr;

    /* Determine the address to advertise with. */
    rc = ble_hs_id_infer_auto(0, &addr.type);
    if (rc != 0) {
        ESP_LOGE(TAG, "error determining addr type; rc=%d", rc);
        return;
    }

    /* Start advertising. */
    struct ble_gap_adv_params adv_params;
    struct ble_hs_adv_fields fields;

    memset(&fields, 0, sizeof fields);
    
    // Set device name
    const char *name = "ESP-NRF-BRIDGE";
    fields.name = (uint8_t *)name;
    fields.name_len = strlen(name);
    fields.name_is_complete = 1;
    rc = ble_gap_adv_set_fields(&fields);
    if (rc != 0) {
        ESP_LOGE(TAG, "error setting adv fields; rc=%d", rc);
        return;
    }

    memset(&adv_params, 0, sizeof adv_params);
    adv_params.conn_mode = BLE_GAP_CONN_MODE_UND;
    adv_params.disc_mode = BLE_GAP_DISC_MODE_GEN;
    rc = ble_gap_adv_start(addr.type, NULL, BLE_HS_FOREVER,
                           &adv_params, bleprph_gap_event, NULL);
    if (rc != 0) {
        ESP_LOGE(TAG, "error starting adv; rc=%d", rc);
        return;
    }
    ESP_LOGI(TAG, "BLE advertising started.");
}

void ble_host_task(void *param) {
    ESP_LOGI(TAG, "BLE Host Task Started");
    nimble_port_run();
    nimble_port_freertos_deinit();
}

void ble_peripheral_init(void) {
    int rc;

    // Nimble init is handled in main via nimble_port_init()
    
    // Init GATT svr
    ble_svc_gap_init();
    ble_svc_gatt_init();

    rc = ble_gatts_count_cfg(gatt_svr_svcs);
    assert(rc == 0);

    rc = ble_gatts_add_svcs(gatt_svr_svcs);
    assert(rc == 0);

    // Set sync callback
    ble_hs_cfg.sync_cb = bleprph_on_sync;

    nimble_port_freertos_init(ble_host_task);
}

// Push to notification if connected
esp_err_t ble_notify_data(const uint8_t* data, uint16_t length) {
    if (!is_ble_connected) return ESP_FAIL;

    struct os_mbuf *om = ble_hs_mbuf_from_flat(data, length);
    if (!om) {
        return ESP_ERR_NO_MEM;
    }

    int rc = ble_gatts_notify_custom(conn_handle, nrf_data_chr_val_handle, om);
    if (rc != 0) {
        // failed to send, mbuf is freed by NimBLE internally on fail?
        // documentation says: ble_gatts_notify_custom consumes the mbuf if it succeeds or returns an error.
        return ESP_FAIL;
    }
    return ESP_OK;
}

bool ble_is_connected(void) {
    return is_ble_connected;
}
