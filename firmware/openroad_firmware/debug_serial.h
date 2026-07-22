#ifndef DEBUG_SERIAL_H
#define DEBUG_SERIAL_H

#include <Arduino.h>
#include <WiFi.h>

#include <freertos/semphr.h>

// 다른 헤더에서 실제로 정의되는 클라이언트 객체 참조
extern WiFiClient sseClients[4];
extern WiFiClient telnetClient;

// 원래의 Serial 객체 백업
HardwareSerial& hwSerial = Serial;

// Serial.print/println 으로 찍는 모든 로그를 USB 시리얼 + 웹 대시보드(SSE) + 텔넷으로
// 동시에 미러링한다. BLE 조종과는 무관하며, 순수 모니터링/디버깅 용도.
class WebSerialClass : public Print {
public:
  WebSerialClass() {
    mutex = xSemaphoreCreateMutex();
  }

  size_t write(uint8_t c) override {
    if (mutex == NULL) {
      size_t len = hwSerial.write(c);
      bufferLine(c);
      return len;
    }
    if (xSemaphoreTake(mutex, portMAX_DELAY) == pdTRUE) {
      size_t len = hwSerial.write(c);
      bufferLine(c);
      xSemaphoreGive(mutex);
      return len;
    }
    return 0;
  }

  size_t write(const uint8_t *buffer, size_t size) override {
    if (mutex == NULL) {
      size_t len = hwSerial.write(buffer, size);
      for (size_t i = 0; i < size; i++) {
        bufferLine(buffer[i]);
      }
      return len;
    }
    if (xSemaphoreTake(mutex, portMAX_DELAY) == pdTRUE) {
      size_t len = hwSerial.write(buffer, size);
      for (size_t i = 0; i < size; i++) {
        bufferLine(buffer[i]);
      }
      xSemaphoreGive(mutex);
      return len;
    }
    return 0;
  }

  void begin(unsigned long baud) {
    hwSerial.begin(baud);
  }

private:
  SemaphoreHandle_t mutex = NULL;
  String lineBuffer = "";
  void bufferLine(uint8_t c) {
    if (c == '\n') {
      String dataToSend = "data: " + lineBuffer + "\n\n";
      for (int i = 0; i < 4; i++) {
        if (sseClients[i]) {
          if (sseClients[i].connected()) {
            sseClients[i].print(dataToSend);
            sseClients[i].flush();
          } else {
            sseClients[i].stop();
          }
        }
      }
      if (telnetClient) {
        if (telnetClient.connected()) {
          telnetClient.println(lineBuffer);
          telnetClient.flush();
        } else {
          telnetClient.stop();
        }
      }
      lineBuffer = "";
    } else if (c != '\r') {
      lineBuffer += (char)c;
    }
  }
};

WebSerialClass DebugSerial;
#define Serial DebugSerial

#endif
