#ifndef MAIN_NRF_RX_H_
#define MAIN_NRF_RX_H_

#include <stdint.h>
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"

#ifdef __cplusplus
extern "C" {
#endif

// 定义数据包结构
struct QueuedPacket {
    uint8_t payload[32];
    double timestamp; // 记录真实收包系统时钟，NTP 未同步前通常为系统启动时间
    uint8_t pipe_id;
};

// 暴露给其他文件使用的对象
extern QueueHandle_t data_queue;

// 函数声明
void initRadio(void);
void Task_Radio(void *pvParameters);

#ifdef __cplusplus
}
#endif

#endif // MAIN_NRF_RX_H_
