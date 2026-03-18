idf_component_register(SRCS "src/main.c" "src/station.c" "src/mirf.c" "src/nrf-rx.c"
                    PRIV_REQUIRES esp_wifi nvs_flash driver esp_driver_spi esp_driver_gpio esp_timer lwip
                    INCLUDE_DIRS "include")
