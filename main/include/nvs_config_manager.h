#pragma once

#include <stdbool.h>
#include <stdint.h>
#include "esp_err.h"

// Config parameter max lengths
#define CONFIG_WIFI_SSID_MAX_LEN 32 + 1
#define CONFIG_WIFI_PW_MAX_LEN   64 + 1
#define CONFIG_MQTT_URI_MAX_LEN  128 + 1
// UUID v4 string: "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx" + NUL
#define CONFIG_UUID_LEN          37

typedef struct {
    char wifi_ssid[CONFIG_WIFI_SSID_MAX_LEN];
    char wifi_pw[CONFIG_WIFI_PW_MAX_LEN];
    char mqtt_uri[CONFIG_MQTT_URI_MAX_LEN];
    uint8_t nrf_rx_addr[5];              // NRF24L01 5-byte address
    uint8_t mqtt_enabled;                // 1 = enable MQTT publish, 0 = disable
    char device_uuid[CONFIG_UUID_LEN];   // UUID v4, generated once on first boot
} AppConfig;

esp_err_t config_manager_init(void);
esp_err_t config_manager_load(AppConfig* config);
esp_err_t config_manager_save(const AppConfig* config);

// If device_uuid in *config is empty, generate a UUID v4 using the
// hardware RNG, save it to NVS, and update *config in place.
esp_err_t config_manager_ensure_uuid(AppConfig* config);

extern AppConfig g_app_config;
