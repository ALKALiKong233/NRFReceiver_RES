idf_component_register(SRCS "src/main.c" "src/station.c"
                    PRIV_REQUIRES esp_wifi nvs_flash
                    INCLUDE_DIRS "include")
