#include "nvs_config_manager.h"
#include <string.h>
#include "nvs_flash.h"
#include "nvs.h"
#include "esp_log.h"

static const char* TAG = "CONFIG_MGR";
static const char* NVS_NAMESPACE = "app_cfg";

// NVS keys
static const char* KEY_WIFI_SSID  = "wifi_ssid";
static const char* KEY_WIFI_PW    = "wifi_pw";
static const char* KEY_MQTT_URI   = "mqtt_uri";
static const char* KEY_NRF_RX     = "nrf_rx_addr";
static const char* KEY_MQTT_EN    = "mqtt_en";

// Default settings
AppConfig g_app_config = {
    .wifi_ssid = "myssid",
    .wifi_pw = "mypassword",
    .mqtt_uri = "mqtt://192.168.1.100:1883",
    .nrf_rx_addr = {0xE7, 0xE7, 0xE7, 0xE7, 0xE7}, // Addr pipe 0 defaults
    .mqtt_enabled = 1
};

esp_err_t config_manager_init(void) {
    esp_err_t err = nvs_flash_init();
    if (err == ESP_ERR_NVS_NO_FREE_PAGES || err == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_LOGW(TAG, "Erasing nvs due to full pages or new version.");
        ESP_ERROR_CHECK(nvs_flash_erase());
        err = nvs_flash_init();
    }
    return err;
}

esp_err_t config_manager_load(AppConfig* config) {
    nvs_handle_t my_handle;
    esp_err_t err;

    err = nvs_open(NVS_NAMESPACE, NVS_READONLY, &my_handle);
    if (err != ESP_OK) {
        if (err == ESP_ERR_NVS_NOT_FOUND) {
            ESP_LOGI(TAG, "Config namespace not found in NVS, using defaults.");
            return ESP_OK; // Use defaults initialized globally
        }
        ESP_LOGE(TAG, "Error opening NVS handle! (%s)", esp_err_to_name(err));
        return err;
    }

    size_t required_size;

    // Load Wi-Fi SSID
    required_size = sizeof(config->wifi_ssid);
    if (nvs_get_str(my_handle, KEY_WIFI_SSID, config->wifi_ssid, &required_size) == ESP_OK) {
        ESP_LOGI(TAG, "Loaded SSID: %s", config->wifi_ssid);
    }

    // Load Wi-Fi PW
    required_size = sizeof(config->wifi_pw);
    if (nvs_get_str(my_handle, KEY_WIFI_PW, config->wifi_pw, &required_size) == ESP_OK) {
        ESP_LOGD(TAG, "Loaded Wi-Fi Password"); // Do not print password
    }

    // Load MQTT URI
    required_size = sizeof(config->mqtt_uri);
    if (nvs_get_str(my_handle, KEY_MQTT_URI, config->mqtt_uri, &required_size) == ESP_OK) {
        ESP_LOGI(TAG, "Loaded MQTT URI: %s", config->mqtt_uri);
    }

    // Load NRF RX Addr
    required_size = sizeof(config->nrf_rx_addr);
    if (nvs_get_blob(my_handle, KEY_NRF_RX, config->nrf_rx_addr, &required_size) == ESP_OK) {
        ESP_LOGI(TAG, "Loaded NRF RX Addr: %02X:%02X:%02X:%02X:%02X",
            config->nrf_rx_addr[0], config->nrf_rx_addr[1], config->nrf_rx_addr[2], config->nrf_rx_addr[3], config->nrf_rx_addr[4]);
    }

    // Load MQTT enabled flag
    uint8_t mqtt_en = 1;
    if (nvs_get_u8(my_handle, KEY_MQTT_EN, &mqtt_en) == ESP_OK) {
        config->mqtt_enabled = mqtt_en;
        ESP_LOGI(TAG, "Loaded mqtt_enabled: %d", config->mqtt_enabled);
    }

    nvs_close(my_handle);
    return ESP_OK;
}

esp_err_t config_manager_save(const AppConfig* config) {
    nvs_handle_t my_handle;
    esp_err_t err;

    err = nvs_open(NVS_NAMESPACE, NVS_READWRITE, &my_handle);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "Error opening NVS handle for write! (%s)", esp_err_to_name(err));
        return err;
    }

    // Write strings
    err = nvs_set_str(my_handle, KEY_WIFI_SSID, config->wifi_ssid);
    if (err != ESP_OK) return err;

    err = nvs_set_str(my_handle, KEY_WIFI_PW, config->wifi_pw);
    if (err != ESP_OK) return err;

    err = nvs_set_str(my_handle, KEY_MQTT_URI, config->mqtt_uri);
    if (err != ESP_OK) return err;

    // Write Blob
    err = nvs_set_blob(my_handle, KEY_NRF_RX, config->nrf_rx_addr, sizeof(config->nrf_rx_addr));
    if (err != ESP_OK) return err;

    // Write MQTT enabled flag
    err = nvs_set_u8(my_handle, KEY_MQTT_EN, config->mqtt_enabled);
    if (err != ESP_OK) return err;

    // Commit changes
    err = nvs_commit(my_handle);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "NVS commit failed! (%s)", esp_err_to_name(err));
    } else {
        ESP_LOGI(TAG, "New config saved to NVS.");
        // Apply globally
        memcpy(&g_app_config, config, sizeof(AppConfig));
    }

    nvs_close(my_handle);
    return ESP_OK;
}
