#ifndef OLED_DISPLAY_H
#define OLED_DISPLAY_H

#include <Wire.h>
#include <Adafruit_GFX.h>
#include <Adafruit_SSD1306.h>

// 128x64 I2C SSD1306 OLED.
// esp32_smart_ticker / Examples_GraphicsTest와 동일한 모듈·배선 기준(ESP32 기본 I2C 핀 SDA=21, SCL=22, 주소 0x3C).
#define OLED_SCREEN_WIDTH 128
#define OLED_SCREEN_HEIGHT 64
#define OLED_RESET_PIN -1
#define OLED_I2C_ADDR 0x3C

Adafruit_SSD1306 display(OLED_SCREEN_WIDTH, OLED_SCREEN_HEIGHT, &Wire, OLED_RESET_PIN);

extern String currentControlMode;

void setupDisplay() {
  if (!display.begin(SSD1306_SWITCHCAPVCC, OLED_I2C_ADDR)) {
    Serial.println("SSD1306 allocation failed");
    return;
  }
  Wire.setClock(400000); // esp32_smart_ticker와 동일하게 I2C 고속 모드

  display.clearDisplay();
  display.setTextColor(WHITE);
  display.setTextSize(1);
  display.setCursor(0, 24);
  display.println("OpenRoad booting...");
  display.display();
}

// 200ms 텔레메트리 주기에 맞춰 호출, BLE로 보내는 값과 동일한 내용을 화면에도 표시
void updateDisplay(
  long distanceCm,
  float rpmLeft,
  float rpmRight,
  int motorLeft,
  int motorRight,
  bool bleConnected,
  bool wifiConnected
) {
  display.clearDisplay();
  display.setTextSize(1);
  display.setTextColor(WHITE);

  // 헤더: 제목 + WF/BL 연결 상태 통합
  display.setCursor(0, 0);
  display.print("OpenRoad");
  display.setCursor(OLED_SCREEN_WIDTH - 56, 0);
  display.print(String(wifiConnected ? "WF:O" : "WF:X") + " " + (bleConnected ? "BL:O" : "BL:X"));
  display.drawLine(0, 10, OLED_SCREEN_WIDTH, 10, WHITE);

  display.setCursor(0, 16);
  display.print("DIST: ");
  display.print(distanceCm);
  display.print("cm");

  display.setCursor(0, 28);
  display.print("RPM  L:");
  display.print((int)rpmLeft);
  display.print(" R:");
  display.print((int)rpmRight);

  display.setCursor(0, 40);
  display.print("PWR  L:");
  display.print(motorLeft);
  display.print(" R:");
  display.print(motorRight);

  // 최하단: 와이파이 정보 대신 조종 모드 표시
  display.setCursor(0, 54);
  display.print("MODE: ");
  display.print(currentControlMode);

  display.display();
}

// OTA(무선 펌웨어 업데이트) 전용 화면. percent가 -1이면 진행률 바 없이 상태 텍스트만 표시(에러 등).
// OTA 진행 중에는 loop()가 updateDisplay()를 부르지 않으므로 화면을 이 함수가 독점한다.
void showOtaStatus(const char* status, int percent) {
  display.clearDisplay();
  display.setTextColor(WHITE);

  display.setTextSize(1);
  display.setCursor(0, 0);
  display.print("FIRMWARE UPDATE");
  display.drawLine(0, 10, OLED_SCREEN_WIDTH, 10, WHITE);

  display.setTextSize(2);
  display.setCursor(0, 20);
  display.print(status);

  if (percent >= 0) {
    display.setTextSize(1);
    display.setCursor(0, 44);
    display.print(percent);
    display.print("%");

    const int barX = 0;
    const int barY = 54;
    const int barW = OLED_SCREEN_WIDTH;
    const int barH = 10;
    display.drawRect(barX, barY, barW, barH, WHITE);
    int fillW = ((barW - 4) * percent) / 100;
    if (fillW > 0) {
      display.fillRect(barX + 2, barY + 2, fillW, barH - 4, WHITE);
    }
  }

  display.display();
}

#endif
