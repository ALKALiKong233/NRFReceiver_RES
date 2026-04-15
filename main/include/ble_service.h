#pragma once

#include "esp_err.h"
#include <stdint.h>
#include <stdbool.h>

// Initialize NimBLE stack and services
void ble_peripheral_init(void);

// Function to push raw binary packet to BLE notify characteristic
// data_payload should be a struct pointer or byte array max ~20-60 bytes depending on MTU
esp_err_t ble_notify_data(const uint8_t* data, uint16_t length);

// Returns true if a BLE client is connected and subscribed to notifications
bool ble_is_connected(void);
