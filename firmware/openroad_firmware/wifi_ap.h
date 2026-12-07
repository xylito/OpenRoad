#ifndef WIFI_AP_H
#define WIFI_AP_H

#include <WiFi.h>
#include <ESPmDNS.h>
#include <WiFiUdp.h>
#include <ArduinoOTA.h>
#include <Preferences.h>

#include "secrets.h"
#include "webserver.h"
#include "telnet.h"

// ===== 모니터링/OTA 전용 WiFi (AP 모드, 조종용 BLE와는 완전히 별개, 항상 병행 실행) =====
// 외부 공유기 없이 로봇이 자체 WiFi 핫스팟을 열어, 노트북/폰이 이 WiFi에 직접 접속하면
// 대시보드(포트 80)/텔넷(포트 23)/무선 펌웨어 업데이트(포트 3232)를 사용할 수 있다.
// 이 WiFi에 아무도 접속하지 않아도 BLE 조종에는 영향이 없다.
const char* ap_ssid = "OpenRoad-Robot";     // WiFi 핫스팟 이름이자 기기 식별용 이름
const char* ap_password = SECRET_AP_PASSWORD;      // secrets.h (8자 이상. 비밀번호 없이 열려면 "")

void setMotorSpeed(int left, int right); // openroad_firmware.ino 에 정의됨 (OTA 시작 시 안전 정지용)
extern float lastOtaDurationSec; // openroad_firmware.ino 에 정의됨, 가장 최근 OTA 소요 시간(초)

static unsigned long ota_start_time = 0;
volatile bool is_ota_updating = false;
static int otaLastReportedPercent = -1;

void setupOTA() {
  // 직전 부팅 이전에 완료된 OTA 소요 시간을 한 번만 복원 (재부팅마다 반복 알림되지 않도록 NVS는 바로 초기화)
  Preferences otaPrefs;
  otaPrefs.begin("ota", false);
  uint32_t savedDurationMs = otaPrefs.getUInt("duration", 0);
  if (savedDurationMs > 0) {
    lastOtaDurationSec = savedDurationMs / 1000.0;
    Serial.printf("Last OTA upload took %.2f s\n", lastOtaDurationSec);
    otaPrefs.putUInt("duration", 0);
  }
  otaPrefs.end();

  Serial.println("Starting WiFi Access Point (monitoring/OTA only)...");
  WiFi.mode(WIFI_AP);

  if (ap_password != NULL && strlen(ap_password) >= 8) {
    WiFi.softAP(ap_ssid, ap_password);
  } else {
    WiFi.softAP(ap_ssid);
  }
  WiFi.setSleep(false); // BLE 조종 반응성에 영향 없도록 WiFi 모뎀 슬립 비활성화

  IPAddress myIP = WiFi.softAPIP();
  Serial.print("AP IP address (Dashboard/OTA IP): ");
  Serial.println(myIP); // 기본값은 보통 192.168.4.1

  ArduinoOTA.setHostname(ap_ssid); // OTA 포트는 ArduinoOTA 기본값인 3232 사용

  ArduinoOTA.onStart([]() {
    is_ota_updating = true;
    otaLastReportedPercent = -1;
    Serial.println("|OTA_STATE|START");
    // 업로드 중 로봇이 폭주하지 않도록 즉시 모터 정지 (safari_linetrace_opt와 동일한 안전장치)
    setMotorSpeed(0, 0);
    // BLE로 조종 중인 앱에도 업데이트 시작을 알림 (앱은 이 상태에서 조종 입력 전송을 멈춰야 함)
    sendTelemetry("OTA:START");
    showOtaStatus("UPLOADING", 0);
    for (int i = 0; i < 4; i++) {
      if (sseClients[i]) sseClients[i].stop();
    }
    if (telnetClient) telnetClient.stop();
    webServer.end();
    telnetServer.end();
    ota_start_time = millis();
    Serial.println(ArduinoOTA.getCommand() == U_FLASH ? "Start updating sketch" : "Start updating filesystem");
  });

  ArduinoOTA.onEnd([]() {
    is_ota_updating = false;
    unsigned long elapsed = millis() - ota_start_time;
    lastOtaDurationSec = elapsed / 1000.0;
    Serial.printf("OTA finished in %.2f s\n", lastOtaDurationSec);

    Preferences otaPrefs;
    otaPrefs.begin("ota", false);
    otaPrefs.putUInt("duration", elapsed);
    otaPrefs.end();

    sendTelemetry("OTA:DONE:" + String(lastOtaDurationSec, 2));
    showOtaStatus("DONE", 100);
  });

  ArduinoOTA.onProgress([](unsigned int progress, unsigned int total) {
    // 업로드 속도 저하 방지를 위해 10% 단위로만 앱/OLED에 진행률을 보고 (매 호출마다 보내지 않음)
    int percent = total > 0 ? (int)((progress * 100UL) / total) : 0;
    if (percent >= otaLastReportedPercent + 10 || percent >= 100) {
      otaLastReportedPercent = percent;
      sendTelemetry("OTA:PROGRESS:" + String(percent));
      showOtaStatus("UPLOADING", percent);
    }
  });

  ArduinoOTA.onError([](ota_error_t error) {
    is_ota_updating = false;
    Serial.printf("OTA Error[%u]: ", error);
    if (error == OTA_AUTH_ERROR) Serial.println("Auth Failed");
    else if (error == OTA_BEGIN_ERROR) Serial.println("Begin Failed");
    else if (error == OTA_CONNECT_ERROR) Serial.println("Connect Failed");
    else if (error == OTA_RECEIVE_ERROR) Serial.println("Receive Failed");
    else if (error == OTA_END_ERROR) Serial.println("End Failed");
    sendTelemetry("OTA:ERROR:" + String((int)error));
    showOtaStatus("ERROR", -1);
  });

  ArduinoOTA.begin();
  Serial.println("OTA Ready on port 3232");

  setupWebServer(); // 포트 80
  setupTelnet();    // 포트 23
}

// WiFi/OTA/웹서버/텔넷 처리 (루프에서 매 사이클 호출, 조종 로직과는 독립적)
void handleWiFi() {
  cleanupDeadClients();
  if (WiFi.getMode() == WIFI_AP) {
    ArduinoOTA.handle();
    handleWebServer();
    handleTelnet();
  }
}

#endif
