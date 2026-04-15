#ifndef STATION_H
#define STATION_H
// Copyright 2015-2024 Espressif Systems (Shanghai) PTE LTD
// Init Wi-Fi as a station and connect to the configured AP.
// ssid/password 从 NVS 配置读取，而非 Kconfig 硬编码。
void wifi_init_sta(const char *ssid, const char *password);
#endif /* STATION_H */