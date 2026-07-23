#ifndef BLE_SERVICE_H
#define BLE_SERVICE_H

#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>

// --- BLE UUID/이름: lib/services/robot_ble_service.dart 와 반드시 동일해야 함 ---
// 서비스/RX UUID는 safari_skrr(DOROLAND SAFARI DRIVE)와 동일하게 맞춤.
// TX(Notify)는 safari_skrr에 대응 캐릭터리스틱이 없어 기존 OpenRoad 값을 유지.
#define BLE_SERVICE_UUID  "4fafc201-1fb5-459e-8fcc-c5c9c331914b"
#define BLE_CHAR_RX_UUID  "beb5483e-36e1-4688-b7f5-ea07361b26a8" // 앱 -> 보드 (Write)
#define BLE_CHAR_TX_UUID  "9bf1103b-834c-47cf-b149-c9e4bcf778a7" // 보드 -> 앱 (Notify)
#define BLE_DEVICE_NAME   "OpenRoad-Robot"

BLECharacteristic *pTxChar;
bool bleDeviceConnected = false;
String currentControlMode = "MANUAL";
int avoidanceThreshold = 30;
String avoidanceBehavior = "Random";
bool ledLeft = false;
bool ledRight = false;

// openroad_firmware.ino 에 정의된 모터/LED 제어 함수
void setMotorSpeed(int left, int right);
void setLeds(bool leftOn, bool rightOn);
void sendTelemetry(const String &line); // 아래에서 정의되지만, 콜백 클래스에서 먼저 사용하므로 전방 선언
void broadcastState(); // 전방 선언
extern void updateOled(); // oled_display.h 에 정의됨
extern float lastOtaDurationSec; // openroad_firmware.ino 에 정의됨, 가장 최근 OTA 소요 시간(초)

class OpenRoadServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer* pServer) override {
    bleDeviceConnected = true;
    Serial.println("|BLE| App connected");
    // 방금 재부팅 전에 OTA가 있었다면, 새로 연결된 앱에 한 번 알려줌 (safari_linetrace_opt 대시보드의 "Last OTA" 표시와 동일한 의도)
    if (lastOtaDurationSec > 0) {
      sendTelemetry("OTA:LAST:" + String(lastOtaDurationSec, 2));
    }
    broadcastState();
  }
  void onDisconnect(BLEServer* pServer) override {
    bleDeviceConnected = false;
    setMotorSpeed(0, 0); // 연결이 끊기면 안전을 위해 즉시 정지
    Serial.println("|BLE| App disconnected, motors stopped");
    pServer->getAdvertising()->start();
  }
};

// 앱에서 오는 명령 파싱: "|MOVE| {left} {right}" (모터), "|LED| {leftOn} {rightOn}" (LED)
class OpenRoadRxCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *pCharacteristic) override {
    String value = pCharacteristic->getValue();
    value.trim();
    if (value.length() == 0) return;

    if (value.startsWith("|MOVE|")) {
      String payload = value.substring(6);
      payload.trim();
      int spaceIdx = payload.indexOf(' ');
      if (spaceIdx > 0) {
        int left = payload.substring(0, spaceIdx).toInt();
        int right = payload.substring(spaceIdx + 1).toInt();
        Serial.printf("|BLE| |MOVE| %4d %4d\n", left, right);
        setMotorSpeed(left, right);
      }
    } else if (value.startsWith("|LED|")) {
      String payload = value.substring(5);
      payload.trim();
      int spaceIdx = payload.indexOf(' ');
      if (spaceIdx > 0) {
        ledLeft = payload.substring(0, spaceIdx).toInt() != 0;
        ledRight = payload.substring(spaceIdx + 1).toInt() != 0;
        Serial.printf("|BLE| |LED|  %4d %4d\n", ledLeft ? 1 : 0, ledRight ? 1 : 0);
        setLeds(ledLeft, ledRight);
        broadcastState();
      }
    } else if (value.startsWith("|MODE|")) {
      String payload = value.substring(6);
      payload.trim();
      currentControlMode = payload;
      Serial.printf("|BLE| |MODE| %s\n", currentControlMode.c_str());
      updateOled();
      broadcastState();
    } else if (value.startsWith("|AVOID|")) {
      String payload = value.substring(7);
      payload.trim();
      int spaceIdx = payload.indexOf(' ');
      if (spaceIdx > 0) {
        avoidanceThreshold = payload.substring(0, spaceIdx).toInt();
        avoidanceBehavior = payload.substring(spaceIdx + 1);
        Serial.printf("|BLE| |AVOID| %d %s\n", avoidanceThreshold, avoidanceBehavior.c_str());
        broadcastState();
      }
    } else {
      Serial.printf("|BLE| %s\n", value.c_str());
    }
  }
};

void setupBle() {
  BLEDevice::init(BLE_DEVICE_NAME);
  BLEServer *pServer = BLEDevice::createServer();
  pServer->setCallbacks(new OpenRoadServerCallbacks());

  BLEService *pService = pServer->createService(BLE_SERVICE_UUID);

  BLECharacteristic *pRxChar = pService->createCharacteristic(
    BLE_CHAR_RX_UUID,
    BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_WRITE_NR
  );
  pRxChar->setCallbacks(new OpenRoadRxCallbacks());

  pTxChar = pService->createCharacteristic(
    BLE_CHAR_TX_UUID,
    BLECharacteristic::PROPERTY_NOTIFY
  );
  pTxChar->addDescriptor(new BLE2902());

  pService->start();
  pServer->getAdvertising()->start();
  Serial.println("|BLE| Advertising started as " BLE_DEVICE_NAME);
}

// BLE로만 notify (Serial에는 안 찍음). DIST:/RPM: 처럼 웹 대시보드에는 opt 스타일 디버그 라인으로
// 따로 찍을 값들은 이걸로 보내서 웹 터미널에 중복으로 안 뜨게 함.
void sendBleTelemetry(const String &line) {
  if (bleDeviceConnected) {
    pTxChar->setValue(line.c_str());
    pTxChar->notify();
  }
}

// BLE notify + Serial(웹 대시보드/텔넷) 둘 다. OTA:/READY 같은 상태 메시지는 웹에도 그대로 보여야 하므로 이걸 사용.
void sendTelemetry(const String &line) {
  Serial.println(line);
  sendBleTelemetry(line);
}

void broadcastState() {
  sendTelemetry("STATE:" + currentControlMode + "," + String(avoidanceThreshold) + "," + avoidanceBehavior + "," + (ledLeft ? "1" : "0") + "," + (ledRight ? "1" : "0"));
}

#endif
