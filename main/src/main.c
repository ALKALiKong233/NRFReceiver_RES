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

#define V_MAX 4095
#define R_REF 10000.0f

static const char *TAG_APP = "APP_LOG";

void Task_LogProcess(void *pvParameters) {
    for (;;) {
        struct QueuedPacket packet;
        // 等待接收队列中的数据，100ms超时循环
        if (xQueueReceive(data_queue, &packet, pdMS_TO_TICKS(100)) == pdTRUE) {
            uint8_t *buf = packet.payload;
            uint8_t sender_id = (buf[0] >> 4) & 0x0F;
            uint8_t channel_id = buf[0] & 0x0F;
            // 未使用的 page_sum 被暂存留做拓展使用
            // uint8_t page_sum = buf[1] >> 4; 
            uint8_t page_idx = buf[1] & 0x0F;

            // ================== JSON 序列化优化 ==================
            // 换用底层固定长度的字符数组构建 JSON
            char json_buf[1024];
            int len = snprintf(json_buf, sizeof(json_buf), 
                               "{\"ts\":%.3f,\"sender\":%d,\"channel\":%d,\"page\":%d,\"res\":[", 
                               packet.timestamp, sender_id, channel_id, page_idx);

            for (uint8_t i = 0; i < 20; i++) {
                uint16_t v = 0;
                uint16_t bitpos = (uint16_t)i * 12;
                for (uint8_t b = 0; b < 12; b++) {
                    uint16_t idx = bitpos + b;
                    if (buf[2 + (idx / 8)] & (1U << (idx % 8))) {
                        v |= (1U << b);
                    }
                }
                
                float r = -1.0;
                if (v < V_MAX) {
                    r = R_REF * v / (float) (4095 - v); 
                }
                
                len += snprintf(json_buf + len, sizeof(json_buf) - len, "%s%.2f", (i == 0 ? "" : ","), r);
            }
            snprintf(json_buf + len, sizeof(json_buf) - len, "]}");
            
            // 使用 ESP-IDF 的日志输出替代 Arduino 的 client.print
            ESP_LOGI(TAG_APP, "%s", json_buf);
        }
    }
}

void app_main(void)
{
    //Initialize NVS
    esp_err_t ret = nvs_flash_init();
    if (ret == ESP_ERR_NVS_NO_FREE_PAGES || ret == ESP_ERR_NVS_NEW_VERSION_FOUND) {
      ESP_ERROR_CHECK(nvs_flash_erase());
      ret = nvs_flash_init();
    }
    ESP_ERROR_CHECK(ret);

    //Init Wi-Fi as a station and connect to the configured AP
    wifi_init_sta();

    // 初始化 NRF24L01 射频模块并附带队列资源申请
    initRadio();

    // 注册 高优先级 RTOS 接收处理广播任务 (这里设为优先级5，可按需调到 configMAX_PRIORITIES-1)
    xTaskCreate(Task_Radio, "Task_Radio", 4096, NULL, 5, NULL);

    // 注册 低优先级 RTOS 队列消费与 JSON 序列化打印任务 (优先级2)
    xTaskCreate(Task_LogProcess, "Task_LogProcess", 4096, NULL, 2, NULL);
}