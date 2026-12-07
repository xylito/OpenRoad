#ifndef WIFI_STA_H
#define WIFI_STA_H

#include <WiFi.h>
#include <ESPmDNS.h>
#include <WiFiUdp.h>
#include <ArduinoOTA.h>
#include <Preferences.h>

#include "secrets.h"
#include "webserver.h"
#include "telnet.h"

// ===== 모니터링/OTA 전용 WiFi (STA 모드, 조종용 BLE와는 완전히 별개, 항상 병행 실행) =====
// 로봇이 기존 WiFi 공유기에 접속해서, 같은 네트워크의 노트북/폰 브라우저로
// 대시보드(포트 80)를 보거나 텔넷(포트 23)으로 디버그 로그를 받거나,
// 무선으로 펌웨어 업데이트(포트 3232, ArduinoOTA 기본값)를 할 수 있게 한다.
// 이 WiFi가 꺼져 있거나 연결에 실패해도 BLE 조종에는 영향이 없다.
// safari_linetrace_opt/ota_sta.h 에 있던 것과 동일한 와이파이 정보를 그대로 사용.
const char* wifi_ssid = SECRET_WIFI_SSID;          // secrets.h
const char* wifi_password = SECRET_WIFI_PASSWORD;  // secrets.h
const char* ota_hostname = "OpenRoad-00";

// ===== 고정 IP 설정 (사용자 IP 대역: 192.168.35.x) =====
// 마지막 옥텟만 .52로 변경함 — safari_linetrace_opt(.51)와 같은 네트워크에 동시에 있을 때
// 고정 IP가 충돌하지 않도록 하기 위함.
IPAddress local_IP(192, 168, 35, 52);
IPAddress gateway(192, 168, 35, 1);
IPAddress subnet(255, 255, 255, 0);
IPAddress primaryDNS(8, 8, 8, 8);
IPAddress secondaryDNS(8, 8, 4, 4);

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

  Serial.println("Connecting to WiFi network (STA)...");
  WiFi.mode(WIFI_STA);

  if (!WiFi.config(local_IP, gateway, subnet, primaryDNS, secondaryDNS)) {
    Serial.println("STA Failed to configure Static IP");
  }

  WiFi.begin(wifi_ssid, wifi_password);

  unsigned long startAttemptTime = millis();
  while (WiFi.status() != WL_CONNECTED && millis() - startAttemptTime < 15000) {
    delay(500);
    Serial.print(".");
  }
  Serial.println("");

  if (WiFi.status() == WL_CONNECTED) {
    WiFi.setSleep(false); // BLE 조종 반응성에 영향 없도록 WiFi 모뎀 슬립 비활성화
    Serial.print("Connected to ");
    Serial.println(wifi_ssid);
    Serial.print("IP address (Dashboard/OTA IP): ");
    Serial.println(WiFi.localIP());
  } else {
    Serial.println("WiFi connection failed. Monitoring/OTA disabled, BLE control still works.");
  }

  ArduinoOTA.setHostname(ota_hostname); // OTA 포트는 ArduinoOTA 기본값인 3232 사용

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
  if (WiFi.status() == WL_CONNECTED) {
    ArduinoOTA.handle();
    handleWebServer();
    handleTelnet();
  }
}

#endif
