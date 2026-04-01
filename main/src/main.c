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
                        // Output JSON
                        // Remove trailing comma from content_buf if it exists
                        if (s->content_len > 0 && s->content_buf[s->content_len - 1] == ',') {
                            s->content_buf[s->content_len - 1] = '\0';
                        }
                        
                        ESP_LOGI(TAG_APP, "{\"ts\":%.0f,\"sender\":%d,\"channel_sum\":%d,\"page\":%d,\"freq\":%d,\"content\":[%s]}", 
                                 s->current_round_time, pipe, s->current_channel_sum, s->current_page_sum, s->current_freq, s->content_buf);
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
                        
                        float r = -1.0;
                        if (v < V_MAX) {
                            r = R_REF * v / (float)(4095 - v); 
                        }
                        len += snprintf(entry_buf + len, sizeof(entry_buf) - len, "%s%.2f", (i == 0 ? "" : ","), r);
                    }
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