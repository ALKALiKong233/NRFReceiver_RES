#include <nrf-rx.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "freertos/queue.h"
#include "freertos/semphr.h"
#include "driver/gpio.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "mirf.h"

static const char *TAG = "NRF_RX";

// 根据需要你在 Kconfig 或头文件中定义这些宏
#define PIN_IRQ   CONFIG_IRQ_GPIO // 假设你在Kconfig里加了中断引脚
#define RX_ID     0x01

#include <sys/time.h>

NRF24_t radio;
uint8_t addr[5] = {0x01, 0xAA, 0xBB, 0xCC, RX_ID};

// FreeRTOS 句柄
QueueHandle_t data_queue;
SemaphoreHandle_t rf24_isr_sema;

// ================== 中断服务 ==================
static void IRAM_ATTR ISR_Read_RF24(void *arg) {
    BaseType_t xHigherPriorityTaskWoken = pdFALSE;
    xSemaphoreGiveFromISR(rf24_isr_sema, &xHigherPriorityTaskWoken);
    if (xHigherPriorityTaskWoken == pdTRUE) {
        portYIELD_FROM_ISR();
    }
}

// ================== 硬件初始化 ==================
void initRadio(void) {
    // 1. 初始化队列与信号量
    rf24_isr_sema = xSemaphoreCreateBinary();
    data_queue = xQueueCreate(10, sizeof(struct QueuedPacket));

    // 2. 将 Kconfig 里的引脚分配给 NRF24_t
    radio.cePin = CONFIG_CE_GPIO;
    radio.csnPin = CONFIG_CSN_GPIO;
    // BLE 广播 ch39 = 2480 MHz，原 NRF ch76 = 2476 MHz 相距仅 4 MHz，存在干扰。
    // 改为 ch50 = 2450 MHz，远离 BLE 广播频道（ch37=2402, ch38=2426, ch39=2480 MHz）。
    // 注意：发送端也需同步修改为相同 channel。
    radio.channel = 50;
    radio.payload = 32;

    // 3. 基础初始化 (注意: 此处需确保在 main 中或者函数前已经调用了 spi_bus_initialize)
    Nrf24_init(&radio);

    // 4. RF24 详细配置
    // 配置速率为 250Kbps
    Nrf24_SetSpeedDataRates(&radio, 2);

    // 开启 0b111 最高发射功率 (SI24R1的特性，可提供约 7dBm 的增益输出)
    // 默认的 Nrf24_SetOutputRF_PWR 只支持到 3，所以我们直接修改 RF_SETUP 寄存器的最低 3 位
    uint8_t rf_setup;
    Nrf24_readRegister(&radio, RF_SETUP, &rf_setup, 1);
    rf_setup = (rf_setup & ~0x07) | 0x07; // 保留速率配置，将最低的三位(RF_PWR 等) 设为 111
    Nrf24_configRegister(&radio, RF_SETUP, rf_setup);

    // 开启所有通道的 AutoAck (EN_AA = 0x3F) 允许发送端收到回执从而节省重发重试时间
    Nrf24_configRegister(&radio, EN_AA, 0x3F);
    
    // 地址宽度默认是 5 字节，打开 Pipe 的接收
    Nrf24_configRegister(&radio, EN_RXADDR, 0x3F); // 开启 Pipe 0~5

    // 分配通道地址: 与发送端(小端序)对齐
    for (int i = 0; i <= 5; ++i) {
        uint8_t pipe_addr[5] = { (uint8_t)(i + 1), 0xAA, 0xBB, 0xCC, 0x01 };

        if (i == 0 || i == 1) {
            Nrf24_writeRegister(&radio, RX_ADDR_P0 + i, pipe_addr, 5);
        } else {
            Nrf24_addRADDR(&radio, i, pipe_addr[0]);
        }
        Nrf24_configRegister(&radio, RX_PW_P0 + i, 32); 
    }

    // 频道同步：十进制 50 信道 (2450 MHz，避开 BLE 广播频道)
    Nrf24_configRegister(&radio, RF_CH, 50);

    // 锁定 Payload 长度 
    radio.payload = 32;

    // Mask IRQ: 屏蔽 TX_DS=1, MAX_RT=1, 开启 RX_DR=0, 开启 16位 CRC, PWR_UP 和 PRIM_RX
    Nrf24_configRegister(&radio, CONFIG, 0x3F);

    // 开始监听
    Nrf24_powerUpRx(&radio);
    Nrf24_flushRx(&radio);
    ESP_LOGI(TAG, "RF24 RX ready");
    Nrf24_printDetails(&radio);

    // 5. 配置 GPIO 并绑定中断
    gpio_config_t io_conf = {
        .pin_bit_mask = (1ULL << PIN_IRQ),
        .mode = GPIO_MODE_INPUT,
        .pull_up_en = GPIO_PULLUP_ENABLE,
        .pull_down_en = GPIO_PULLDOWN_DISABLE,
        .intr_type = GPIO_INTR_NEGEDGE  // 下降沿触发 FALLING
    };
    gpio_config(&io_conf);

    // 注册 ISR
    // 注意：整个工程正常只需调用一次 gpio_install_isr_service(0);
    gpio_install_isr_service(0);
    gpio_isr_handler_add(PIN_IRQ, ISR_Read_RF24, NULL);
}


void Task_Radio(void *pvParameters) {
    for (;;) {
        // 等待中断信号或 10ms 超时 (较短超时可做兜底)
        if (xSemaphoreTake(rf24_isr_sema, pdMS_TO_TICKS(10)) == pdTRUE || Nrf24_dataReady(&radio)) {
            
            // 安全检查：如果模块没正常连接(例如连线不对，SPI读出来全是0xFF或0x00)，会陷入无限死循环
            uint8_t current_status = Nrf24_getStatus(&radio);
            if (current_status == 0xFF || current_status == 0x00) {
                ESP_LOGE(TAG, "NRF24L01 has SPI communication error (status: 0x%02X)", current_status);
                vTaskDelay(pdMS_TO_TICKS(1000));
                continue;
            }

            uint8_t max_loop = 0;
            while (Nrf24_dataReady(&radio) && max_loop < 30) {
                max_loop++;
                struct QueuedPacket packet;
                packet.pipe_id = Nrf24_getDataPipe(&radio);
                Nrf24_getData(&radio, packet.payload); 
                
                // 确保清除 RF24 模块中断标志，否则 IRQ 永远拉低卡死不再触发下降沿
                uint8_t status_clear = (1 << RX_DR) | (1 << TX_DS) | (1 << MAX_RT);
                Nrf24_configRegister(&radio, STATUS, status_clear);

                struct timeval tv;
                gettimeofday(&tv, NULL);
                packet.timestamp = tv.tv_sec + tv.tv_usec / 1000000.0;

                // 写入环形队列
                if (xQueueSend(data_queue, &packet, 0) != pdTRUE) {
                    struct QueuedPacket dummy;
                    xQueueReceive(data_queue, &dummy, 0);
                    xQueueSend(data_queue, &packet, 0);
                }
            }
        }
    }
}
