// OpenRoad 펌웨어 (ESP32)
// - 조종: BLE (앱과 항상 통신, lib/services/robot_ble_service.dart 프로토콜과 동일)
// - 모니터링/OTA: WiFi(AP 또는 STA 택1) + HTTP(80) + Telnet(23) + ArduinoOTA(3232), 조종과 무관하게 병행 실행
//   -> safari_linetrace_opt와 동일하게, 아래 두 줄 중 쓸 모드만 주석 해제해서 전환한다. 기본은 STA.
//
// 핀 배치는 /Volumes/Develop/Repos/PROJECT/OpenRoad/src/main.cpp (실제 OpenRoad 펌웨어)에서 확인한
// 실측값으로 교체함. 이전에 추정으로 넣었던 값(LED 15/2, 배터리 34, 초음파 TRIG5/ECHO19, 엔코더 35/39)은
// 전부 틀렸었음 — 특히 엔코더 35/39는 ESP32 입력전용 핀이라 풀업 자체가 불가능해서 애초에 동작할 수 없었음.

#include "debug_serial.h"
#include "ble_service.h"
#include "oled_display.h"
//#include "wifi_ap.h"
#include "wifi_sta.h"

// 가장 최근 OTA 소요 시간(초). 0이면 "직전 부팅 이후 OTA 없음". wifi_ap.h/wifi_sta.h가 NVS에서 복원하고,
// OTA 완료 시 갱신하며, ble_service.h가 새 BLE 연결마다 한 번 앱으로 알려주는 데 사용.
float lastOtaDurationSec = 0;

// ===== 모터 핀 (기존 DORO 계열 프로젝트와 동일) =====
#define MOTOR1_PWM1 26
#define MOTOR1_PWM2 27
#define MOTOR2_PWM1 4
#define MOTOR2_PWM2 18

// ===== LED 핀 (실측값) =====
#define LED_LEFT_PIN 13
#define LED_RIGHT_PIN 23

// ===== 초음파 거리 센서 HC-SR04 (실측값, ECHO는 1k:2k 분배 저항 경유) =====
#define ULTRASONIC_TRIG_PIN 19
#define ULTRASONIC_ECHO_PIN 14

// ===== 휠 엔코더 (RPM 계산용, 실측값) =====
#define ENCODER_L_PIN 25
#define ENCODER_R_PIN 33
const int PULSES_PER_REV = 20; // 엔코더 디스크 슬롯 수

volatile unsigned long encoderLCount = 0;
volatile unsigned long encoderRCount = 0;
volatile unsigned long lastEncLMicros = 0;
volatile unsigned long lastEncRMicros = 0;

// 엔코더 ISR 디바운스: 실제 펄스는 최고 회전에서도 ~5ms 간격인데, 모터 PWM EMI로 유도되는
// 가짜 펄스는 마이크로초 단위로 몰려서 들어옴. 1ms 미만 간격 엣지는 노이즈로 보고 무시한다.
// 이걸로 RPM 폭주(예: 3780)와, 노이즈 인터럽트 폭주로 인한 CPU 선점(주행 버벅임)을 동시에 잡음.
const unsigned long ENC_MIN_INTERVAL_US = 2000;
void IRAM_ATTR onEncoderL() {
  unsigned long now = micros();
  if (now - lastEncLMicros >= ENC_MIN_INTERVAL_US) { encoderLCount++; lastEncLMicros = now; }
}
void IRAM_ATTR onEncoderR() {
  unsigned long now = micros();
  if (now - lastEncRMicros >= ENC_MIN_INTERVAL_US) { encoderRCount++; lastEncRMicros = now; }
}

int lastMotorL = 0;
int lastMotorR = 0;

void setMotorSpeed(int left, int right) {
  left = constrain(left, -255, 255);
  right = constrain(right, -255, 255);
  lastMotorL = left;
  lastMotorR = right;

  if (left >= 0) { analogWrite(MOTOR1_PWM1, left); analogWrite(MOTOR1_PWM2, 0); }
  else { analogWrite(MOTOR1_PWM1, 0); analogWrite(MOTOR1_PWM2, -left); }

  if (right >= 0) { analogWrite(MOTOR2_PWM1, right); analogWrite(MOTOR2_PWM2, 0); }
  else { analogWrite(MOTOR2_PWM1, 0); analogWrite(MOTOR2_PWM2, -right); }
}

void setLeds(bool leftOn, bool rightOn) {
  digitalWrite(LED_LEFT_PIN, leftOn ? HIGH : LOW);
  digitalWrite(LED_RIGHT_PIN, rightOn ? HIGH : LOW);
}

// 초음파 1회 측정. 유효한 에코면 cm(2~400), 에코 없음/범위밖이면 -1(측정 실패) 반환.
long readUltrasonicRaw() {
  digitalWrite(ULTRASONIC_TRIG_PIN, LOW); delayMicroseconds(2);
  digitalWrite(ULTRASONIC_TRIG_PIN, HIGH); delayMicroseconds(10);
  digitalWrite(ULTRASONIC_TRIG_PIN, LOW);
  long duration = pulseIn(ULTRASONIC_ECHO_PIN, HIGH, 25000); // 25ms 타임아웃(약 400cm)
  if (duration == 0) return -1;      // 에코 없음(측정 실패)
  long cm = duration / 58;           // us -> cm
  if (cm < 2 || cm > 400) return -1; // HC-SR04 유효범위 밖 = 노이즈
  return cm;
}

// 초음파 강건 필터:
//  1) 유효 측정값만 median 버퍼에 넣어 단발 스파이크 제거 (예: 진짜 70들 사이의 튐)
//  2) 에코 실패(-1)는 즉시 400으로 떨어뜨리지 않고 직전 값을 잠깐 유지 → "잦은 드롭아웃"으로 인한
//     70↔400 깜빡임 방지. 실패가 ULTRA_MISS_LIMIT만큼 연속되면 그제서야 "진짜 범위 밖(400)"으로 확정.
const int ULTRA_FILTER_SIZE = 5;
const int ULTRA_MISS_LIMIT = 5; // 60ms * 5 = 300ms 연속 에코 실패 시 "범위 밖(400)" 확정
long ultraValid[ULTRA_FILTER_SIZE] = {400, 400, 400, 400, 400};
int ultraIdx = 0;
int ultraMissCount = 0;
long ultraReported = 400;

long readUltrasonicFiltered() {
  long raw = readUltrasonicRaw();

  if (raw > 0) {
    // 유효 측정: median 버퍼 갱신
    ultraValid[ultraIdx] = raw;
    ultraIdx = (ultraIdx + 1) % ULTRA_FILTER_SIZE;
    ultraMissCount = 0;

    long sorted[ULTRA_FILTER_SIZE];
    memcpy(sorted, ultraValid, sizeof(ultraValid));
    for (int i = 0; i < ULTRA_FILTER_SIZE - 1; i++) {
      for (int j = i + 1; j < ULTRA_FILTER_SIZE; j++) {
        if (sorted[j] < sorted[i]) { long t = sorted[i]; sorted[i] = sorted[j]; sorted[j] = t; }
      }
    }
    ultraReported = sorted[ULTRA_FILTER_SIZE / 2];
  } else {
    // 에코 실패: 잠깐은 직전 값 유지, 오래 지속되면 400으로 확정
    ultraMissCount++;
    if (ultraMissCount >= ULTRA_MISS_LIMIT) {
      ultraReported = 400;
      for (int i = 0; i < ULTRA_FILTER_SIZE; i++) ultraValid[i] = 400; // 버퍼도 비워 다음 값 오염 방지
    }
  }
  return ultraReported;
}

// 현재 모터 명령(L,R)으로부터 대략적인 주행 상태를 분류 (safari_linetrace_opt와 동일한 문구 사용).
// 임계값은 대략적인 기준이며, 웹 대시보드의 차량 이미지 회전/터미널 필터 프리셋과 짝을 이룸.
String classifyAction(int motorL, int motorR) {
  if (motorL == 0 && motorR == 0) return "정지";
  int y = motorL + motorR; // 전후진 성분 (양수: 전진)
  int x = motorL - motorR; // 좌우회전 성분 (양수: 우회전, 좌우 모터 arcade mix의 역산)
  if (abs(y) >= abs(x) * 2) {
    return y >= 0 ? "직진" : "후진";
  } else if (x > 0) {
    return abs(x) > 300 ? "우회전 더" : "우회전";
  } else {
    return abs(x) > 300 ? "좌회전 더" : "좌회전";
  }
}

void setup() {
  setCpuFrequencyMhz(240);
  Serial.begin(115200);

  pinMode(MOTOR1_PWM1, OUTPUT); pinMode(MOTOR1_PWM2, OUTPUT);
  pinMode(MOTOR2_PWM1, OUTPUT); pinMode(MOTOR2_PWM2, OUTPUT);

  // --- 모터 PWM 주파수 설정 (중요) ---
  // 기본 주파수(약 1kHz)에서는 저속(낮은 듀티)일 때 모터가 정지 마찰을 못 이겨 안 굴러감.
  // 25Hz 극저주파로 낮추면 저속에서도 토크가 살아나 잘 굴러감. (safari_drive.ino와 동일한 처리)
  analogWriteFrequency(MOTOR1_PWM1, 25);
  analogWriteFrequency(MOTOR1_PWM2, 25);
  analogWriteFrequency(MOTOR2_PWM1, 25);
  analogWriteFrequency(MOTOR2_PWM2, 25);

  pinMode(LED_LEFT_PIN, OUTPUT); pinMode(LED_RIGHT_PIN, OUTPUT);
  pinMode(ULTRASONIC_TRIG_PIN, OUTPUT);
  pinMode(ULTRASONIC_ECHO_PIN, INPUT);
  pinMode(ENCODER_L_PIN, INPUT_PULLUP);
  pinMode(ENCODER_R_PIN, INPUT_PULLUP);
  attachInterrupt(digitalPinToInterrupt(ENCODER_L_PIN), onEncoderL, RISING);
  attachInterrupt(digitalPinToInterrupt(ENCODER_R_PIN), onEncoderR, RISING);

  setMotorSpeed(0, 0);

  setupDisplay(); // OLED 128x64 상태 표시, 조종/통신과 무관
  setupBle(); // 조종용 BLE, 항상 유지
  setupOTA(); // 모니터링/OTA용 WiFi, 조종과 무관하게 병행 실행

  Serial.println("OpenRoad firmware ready. BLE = control, WiFi = monitoring/OTA only.");
  sendTelemetry("READY");
}

long currentDistance = 400; // 최신 초음파 거리 값

void loop() {
  // OTA 진행 중에는 모터/센서/BLE 처리를 건너뛰고 OTA 전송에 집중 (업로드 중 안전 정지는 wifi_ap.h/wifi_sta.h에서 처리됨)
  if (is_ota_updating) {
    ArduinoOTA.handle();
    yield();
    return;
  }

  handleWiFi(); // WiFi/OTA/웹서버/텔넷 (모니터링 전용, BLE 조종에 영향 없음)

  // ===== 초음파 샘플링 (60ms 주기) =====
  // HC-SR04는 데이터시트상 한 번 쏘고 최소 60ms 기다려야 함. 더 빨리 쏘면 이전 핑의 에코가
  // 아직 울리는 중이라 서로 간섭(cross-talk)해서 400↔실제값으로 튐. (opt의 5ms는 아날로그 IR
  // 센서용이라 초음파엔 그대로 쓰면 안 됨.) 엔코더는 인터럽트로 누적되므로 여기선 초음파만 잰다.
  static unsigned long lastSampleTime = 0;
  if (millis() - lastSampleTime >= 60) {
    lastSampleTime = millis();
    currentDistance = readUltrasonicFiltered();
  }

  // ===== 100ms 마다 텔레메트리 전송 + 화면/웹 대시보드 표시 =====
  static unsigned long lastTelemetryTime = 0;
  if (millis() - lastTelemetryTime >= 100) {
    lastTelemetryTime = millis();

    noInterrupts();
    unsigned long lCount = encoderLCount;
    unsigned long rCount = encoderRCount;
    encoderLCount = 0;
    encoderRCount = 0;
    interrupts();

    // 100ms 동안의 펄스 수 -> RPM 환산 (60000ms / 100ms = 600)
    float rpmLeft = (lCount / (float)PULSES_PER_REV) * 600.0;
    float rpmRight = (rCount / (float)PULSES_PER_REV) * 600.0;

    // 단일 채널 엔코더는 회전 방향을 직접 감지 못하므로, 모터 명령 부호로 전/후진 방향을 입힘.
    // (모터가 음수 명령이면 후진 -> RPM도 음수로 표시)
    if (lastMotorL < 0) rpmLeft = -rpmLeft;
    if (lastMotorR < 0) rpmRight = -rpmRight;

    // 앱(BLE)용 텔레메트리를 |RAW| 양식으로 전송
    char rawBuf[32];
    snprintf(rawBuf, sizeof(rawBuf), "|RAW| %4ld %4d %4d", currentDistance, (int)rpmLeft, (int)rpmRight);
    sendBleTelemetry(String(rawBuf));

    // 웹 대시보드/텔넷용 opt 스타일 디버그 라인 (BLE로는 안 나감)
    String action = classifyAction(lastMotorL, lastMotorR);
    Serial.printf("|RAW| %4ld %4d %4d | %s\n", currentDistance, (int)rpmLeft, (int)rpmRight, action.c_str());

    updateDisplay(
      currentDistance, rpmLeft, rpmRight,
      lastMotorL, lastMotorR,
      bleDeviceConnected, WiFi.status() == WL_CONNECTED
    );
  }
}
