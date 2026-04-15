#include <string.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "freertos/event_groups.h"
#include "esp_system.h"
#include "esp_wifi.h"
#include "esp_event.h"
#include "esp_log.h"
#include "nvs_flash.h"

#include "lwip/err.h"
#include "lwip/sys.h"

#include "station.h"
#include "nrf-rx.h"
#include "mqtt_client.h"
#include "esp_sntp.h"
#include <time.h>
#include <sys/time.h>

#include "nvs_config_manager.h"
#include "ble_service.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"

#define V_MAX 4095
#define R_REF 10000.0f

static const char *TAG_APP = "APP_LOG";

esp_mqtt_client_handle_t mqtt_client = NULL;

static void mqtt_event_handler(void *handler_args, esp_event_base_t base, int32_t event_id, void *event_data)
{
    esp_mqtt_event_handle_t event = event_data;
    switch ((esp_mqtt_event_id_t)event_id) {
    case MQTT_EVENT_CONNECTED:
        ESP_LOGI(TAG_APP, "MQTT_EVENT_CONNECTED");
        break;
    case MQTT_EVENT_DISCONNECTED:
        ESP_LOGI(TAG_APP, "MQTT_EVENT_DISCONNECTED");
        break;
    case MQTT_EVENT_PUBLISHED:
        ESP_LOGD(TAG_APP, "MQTT_EVENT_PUBLISHED, msg_id=%d", event->msg_id);
        break;
    case MQTT_EVENT_ERROR:
        ESP_LOGI(TAG_APP, "MQTT_EVENT_ERROR");
        break;
    default:
        break;
    }
}

// Track state for each sender (0-5)
typedef struct {
    double time_offset;
    double current_round_time;
    uint8_t current_channel_sum;
    uint8_t current_page_sum;
    uint8_t current_freq;
    char* content_buf;
    size_t content_len;
    size_t content_cap;
    bool in_round;
    bool is_calibrated;
} SenderState;

void Task_LogProcess(void *pvParameters) {
    SenderState states[6];
    memset(states, 0, sizeof(states));
    for (int i = 0; i < 6; i++) {
        states[i].content_cap = 2048; // Initial capacity
        states[i].content_buf = (char*)malloc(states[i].content_cap);
        if (states[i].content_buf) {
            states[i].content_buf[0] = '\0';
        }
        states[i].content_len = 0;
        states[i].is_calibrated = false;
    }

    for (;;) {
        struct QueuedPacket packet;
        if (xQueueReceive(data_queue, &packet, pdMS_TO_TICKS(100)) == pdTRUE) {
            uint8_t *buf = packet.payload;
            uint8_t pipe = packet.pipe_id;
            if (pipe >= 6) continue;
            
            SenderState *s = &states[pipe];

            if (buf[0] == 0xFF) {
                if (buf[1] == 0x0F) {
                    // Time calibration packet: 0xFF 0x0F <deviceChannel> <year_low> <mon> <day> <hour> <min> <sec>
                    struct tm t = {0};
                    t.tm_year = buf[3] + 100; // Assumes year_low is years since 2000, tm_year is years since 1900
                    t.tm_mon = buf[4] - 1; // months since January
                    t.tm_mday = buf[5];
                    t.tm_hour = buf[6];
                    t.tm_min = buf[7];
                    t.tm_sec = buf[8];
                    double tx_time = (double)mktime(&t);
                    s->time_offset = packet.timestamp - tx_time;
                    s->is_calibrated = true;
                }
                else if (buf[1] == 0xF0) {
                    // Round start: 0xFF 0xF0 <year_low> <mon> <day> <hour> <min> <sec> <ADC_CH_INFO> <ADC_BUFFER_SIZE>
                    struct tm t = {0};
                    t.tm_year = buf[2] + 100; 
                    t.tm_mon = buf[3] - 1;
                    t.tm_mday = buf[4];
                    t.tm_hour = buf[5];
                    t.tm_min = buf[6];
                    t.tm_sec = buf[7];
                    double base_time = (double)mktime(&t);
                    
                    // 对错过了 0x0F 包未完成校准的设备，在第一个发来的数据页对齐时间
                    if (!s->is_calibrated) {
                        s->time_offset = packet.timestamp - base_time;
                        s->is_calibrated = true;
                    }
                    
                    s->current_round_time = base_time + s->time_offset;
                    s->current_channel_sum = buf[8] >> 4;
                    s->current_page_sum = buf[8] & 0x0F;
                    s->current_freq = buf[9];
                    s->in_round = true;
                    s->content_len = 0;
                    if (s->content_buf) s->content_buf[0] = '\0';
                }
                else if (buf[1] == 0xF1) {
                    // Round end: 0xFF 0xF1
                    if (s->in_round && s->content_buf) {
                        // Notify over BLE if requested and client is connected
                        if (ble_is_connected()) {
                            // Struct to hold raw byte payload per channel: [channel, page, values(20*2=40 bytes)] -> 42 bytes
                            // Note: this represents parsing it locally for BLE streams.
                            // In this iteration to remain simple over BLE we can push small packets in real time 
                            // below in the standard parsing block. Or we can just send summary packets here.
                        }
                        
                        // Output JSON...
                        // Remove trailing comma from content_buf if it exists
                        if (s->content_len > 0 && s->content_buf[s->content_len - 1] == ',') {
                            s->content_buf[s->content_len - 1] = '\0';
                        }
                        
                        size_t pub_len = s->content_len + 384; // 256 base + 128 for uuid field
                        char *pub_buf = malloc(pub_len);
                        if (pub_buf) {
                            snprintf(pub_buf, pub_len,
                                     "{\"uuid\":\"%s\",\"ts\":%.0f,\"sender\":%d,\"channel_sum\":%d,\"page\":%d,\"freq\":%d,\"content\":[%s]}",
                                     g_app_config.device_uuid,
                                     s->current_round_time, pipe, s->current_channel_sum, s->current_page_sum, s->current_freq, s->content_buf);
                            ESP_LOGI(TAG_APP, "%s", pub_buf);
                            
                            if (mqtt_client) {
                                // 发送解析出来的 JSON 数据到 MQTT，QoS 为 0
                                esp_mqtt_client_publish(mqtt_client, "nrfrx/data", pub_buf, 0, 0, 0);
                            }
                            free(pub_buf);
                        }
                    }
                    s->in_round = false;
                }
            } else {
                // Data packet
                if (s->in_round && s->content_buf) {
                    uint8_t channel_id = buf[0] & 0x0F;
                    uint8_t page_idx = buf[1] & 0x0F;

                    char entry_buf[512];
                    int len = snprintf(entry_buf, sizeof(entry_buf), "{\"channel\":%d,\"page\":%d,\"res\":[", channel_id, page_idx);

                    for (uint8_t i = 0; i < 20; i++) {
                        uint16_t v = 0;
                        uint16_t bitpos = (uint16_t)i * 12;
                        for (uint8_t b = 0; b < 12; b++) {
                            uint16_t idx = bitpos + b;
                            if (buf[2 + (idx / 8)] & (1U << (idx % 8))) {
                                v |= (1U << b);
                            }
                        }

                        float r = -1.0f;
                        if (v < V_MAX) {
                            r = R_REF * v / (float)(4095 - v);
                        }
                        len += snprintf(entry_buf + len, sizeof(entry_buf) - len, "%s%.2f", (i == 0 ? "" : ","), r);
                    }

                    // Send JSON over BLE (closed, no trailing comma)
                    int close_len = snprintf(entry_buf + len, sizeof(entry_buf) - len, "]}");
                    if (ble_is_connected()) {
                        ble_notify_data((uint8_t*)entry_buf, (uint16_t)(len + close_len));
                    }

                    // Append trailing comma for MQTT content_buf accumulation
                    snprintf(entry_buf + len, sizeof(entry_buf) - len, "]},");

                    size_t entry_len = strlen(entry_buf);
                    if (s->content_len + entry_len + 1 > s->content_cap) {
                        s->content_cap *= 2;
                        char* new_buf = (char*)realloc(s->content_buf, s->content_cap);
                        if (new_buf) {
                            s->content_buf = new_buf;
                        } else {
                            // Allocation failure, handle gracefully
                            continue;
                        }
                    }
                    
                    strcpy(s->content_buf + s->content_len, entry_buf);
                    s->content_len += entry_len;
                }
            }
        }
    }
}

static void initialize_sntp(void)
{
    ESP_LOGI(TAG_APP, "Initializing SNTP");
    esp_sntp_setoperatingmode(SNTP_OPMODE_POLL);
    esp_sntp_setservername(0, CONFIG_SNTP_SERVER_NAME);
    esp_sntp_init();

    // 等待时间同步
    time_t now = 0;
    struct tm timeinfo = { 0 };
    int retry = 0;
    const int retry_count = 15;
    while (sntp_get_sync_status() == SNTP_SYNC_STATUS_RESET && ++retry < retry_count) {
        ESP_LOGI(TAG_APP, "Waiting for system time to be set... (%d/%d)", retry, retry_count);
        vTaskDelay(2000 / portTICK_PERIOD_MS);
    }
    
    // 设置时区为中国标准时间 (CST, UTC+8)
    setenv("TZ", "CST-8", 1);
    tzset();

    time(&now);
    localtime_r(&now, &timeinfo);
    
    char strftime_buf[64];
    strftime(strftime_buf, sizeof(strftime_buf), "%c", &timeinfo);
    ESP_LOGI(TAG_APP, "The current date/time in Shanghai is: %s", strftime_buf);
}

void app_main(void)
{
    // Initialize custom configuration from NVS
    ESP_ERROR_CHECK(config_manager_init());
    config_manager_load(&g_app_config);
    // Generate and persist a UUID v4 on first boot (no-op if already exists)
    config_manager_ensure_uuid(&g_app_config);

    // Initialize NimBLE stack (Must be before wifi possibly?)
    ESP_ERROR_CHECK(nimble_port_init());
    ble_peripheral_init();

    // 使用从 NVS 加载的配置连接 Wi-Fi（而非 Kconfig 编译时硬编码）
    wifi_init_sta(g_app_config.wifi_ssid, g_app_config.wifi_pw);

    // 启用 Modem-sleep 模式 (Min Modem)，在网络空闲时不关闭 CPU 但会自动关闭 Wi-Fi 射频模块以降低功耗
    esp_wifi_set_ps(WIFI_PS_MIN_MODEM);

    // 在 Wi-Fi 连接成功后初始化 SNTP 获取网络时间
    initialize_sntp();

    // MQTT Initialization (using URI from loaded config, only if enabled)
    if (g_app_config.mqtt_enabled) {
        esp_mqtt_client_config_t mqtt_cfg = {
            .broker.address.uri = g_app_config.mqtt_uri,
        };
        mqtt_client = esp_mqtt_client_init(&mqtt_cfg);
        esp_mqtt_client_register_event(mqtt_client, ESP_EVENT_ANY_ID, mqtt_event_handler, NULL);
        esp_mqtt_client_start(mqtt_client);
        ESP_LOGI(TAG_APP, "MQTT enabled, connecting to %s", g_app_config.mqtt_uri);
    } else {
        ESP_LOGI(TAG_APP, "MQTT disabled by config.");
    }

    // 初始化 NRF24L01 射频模块并附带队列资源申请
    initRadio();

    // 使用 FreeRTOS 最高优先级，确保任何任务（NimBLE、MQTT、Wi-Fi 协议栈）都无法抢占
    // Task_Radio，保证 NRF24L01 FIFO 被及时清空。
    xTaskCreate(Task_Radio, "Task_Radio", 4096, NULL, configMAX_PRIORITIES - 1, NULL);

    // 注册 低优先级 RTOS 队列消费与 JSON 序列化打印任务 (优先级2)
    xTaskCreate(Task_LogProcess, "Task_LogProcess", 8192, NULL, 2, NULL);
}