#ifndef WEBSERVER_H
#define WEBSERVER_H

#include <WiFi.h>
#include "dashboard.h"

WiFiServer webServer(80);   // HTTP 기본 포트 80
WiFiClient sseClients[4];   // 실시간 대시보드 로그 스트리밍용 SSE 클라이언트 (최대 4명)

// openroad_firmware.ino 에 정의됨. 대시보드의 /move, /led HTTP 조종 엔드포인트에서 직접 호출.
void setMotorSpeed(int left, int right);
void setLeds(bool leftOn, bool rightOn);

void setupWebServer() {
  webServer.begin();
}

// "l=120&r=-80" 같은 쿼리 문자열에서 정수 파라미터 값을 뽑아냄. 없으면 0.
int queryParamInt(const String &query, const String &key) {
  int idx = query.indexOf(key + "=");
  if (idx < 0) return 0;
  idx += key.length() + 1;
  int end = query.indexOf('&', idx);
  String val = (end < 0) ? query.substring(idx) : query.substring(idx, end);
  return val.toInt();
}

String queryParamString(const String &query, const String &key) {
  int idx = query.indexOf(key + "=");
  if (idx < 0) return "";
  idx += key.length() + 1;
  int end = query.indexOf('&', idx);
  String val = (end < 0) ? query.substring(idx) : query.substring(idx, end);
  return val;
}

// 끊어진 SSE/Telnet 클라이언트 소켓을 사전 회수하여 OTA용 소켓 풀 확보
void cleanupDeadClients() {
  for (int i = 0; i < 4; i++) {
    if (sseClients[i] && !sseClients[i].connected()) {
      sseClients[i].stop();
    }
  }
  if (telnetClient && !telnetClient.connected()) {
    telnetClient.stop();
  }
}

void handleWebServer() {
  WiFiClient client = webServer.accept();
  if (client) {
    String currentLine = "";
    boolean isGetEvents = false;
    boolean isGetRoot = false;
    boolean isMove = false;
    boolean isLed = false;
    boolean isMode = false;
    boolean isAvoid = false;
    String moveQuery, ledQuery, modeQuery, avoidQuery;

    // 모터 제어 루프 방해 방지를 위해 헤더 파싱에 최대 15ms 타임아웃 적용
    unsigned long parsingStart = millis();
    while (client.connected() && (millis() - parsingStart < 15)) {
      if (client.available()) {
        char c = client.read();
        if (c == '\n') {
          if (currentLine.length() == 0) break; // 헤더 완료
          if (currentLine.indexOf("GET /move?") >= 0) {
            isMove = true;
            int qStart = currentLine.indexOf('?') + 1;
            int qEnd = currentLine.indexOf(' ', qStart);
            moveQuery = currentLine.substring(qStart, qEnd);
          } else if (currentLine.indexOf("GET /led?") >= 0) {
            isLed = true;
            int qStart = currentLine.indexOf('?') + 1;
            int qEnd = currentLine.indexOf(' ', qStart);
            ledQuery = currentLine.substring(qStart, qEnd);
          } else if (currentLine.indexOf("GET /mode?") >= 0) {
            isMode = true;
            int qStart = currentLine.indexOf('?') + 1;
            int qEnd = currentLine.indexOf(' ', qStart);
            modeQuery = currentLine.substring(qStart, qEnd);
          } else if (currentLine.indexOf("GET /avoid?") >= 0) {
            isAvoid = true;
            int qStart = currentLine.indexOf('?') + 1;
            int qEnd = currentLine.indexOf(' ', qStart);
            avoidQuery = currentLine.substring(qStart, qEnd);
          } else if (currentLine.indexOf("GET /events") >= 0) {
            isGetEvents = true;
          } else if (currentLine.indexOf("GET / ") >= 0) {
            isGetRoot = true;
          }
          currentLine = "";
        } else if (c != '\r') {
          currentLine += c;
        }
      }
    }

    if (isMove) {
      // 웹 대시보드 조종: /move?l={-255..255}&r={-255..255}
      int left = constrain(queryParamInt(moveQuery, "l"), -255, 255);
      int right = constrain(queryParamInt(moveQuery, "r"), -255, 255);
      setMotorSpeed(left, right);
      client.println("HTTP/1.1 200 OK");
      client.println("Content-Type: text/plain");
      client.println("Access-Control-Allow-Origin: *");
      client.println("Connection: close");
      client.println();
      client.println("ok");
      client.stop();
    } else if (isLed) {
      // 웹 대시보드 LED 토글: /led?l={0,1}&r={0,1}
      extern bool ledLeft;
      extern bool ledRight;
      extern void broadcastState();
      ledLeft = queryParamInt(ledQuery, "l") != 0;
      ledRight = queryParamInt(ledQuery, "r") != 0;
      setLeds(ledLeft, ledRight);
      broadcastState();
      client.println("HTTP/1.1 200 OK");
      client.println("Content-Type: text/plain");
      client.println("Access-Control-Allow-Origin: *");
      client.println("Connection: close");
      client.println();
      client.println("ok");
      client.stop();
    } else if (isMode) {
      // 웹 대시보드 모드 전환: /mode?val={MANUAL,TILT,AUTO,YOLO}
      extern String currentControlMode;
      extern void broadcastState();
      extern void updateOled();
      String modeVal = queryParamString(modeQuery, "val");
      if (modeVal.length() > 0) {
        currentControlMode = modeVal;
        updateOled();
        broadcastState();
      }
      client.println("HTTP/1.1 200 OK");
      client.println("Content-Type: text/plain");
      client.println("Access-Control-Allow-Origin: *");
      client.println("Connection: close");
      client.println();
      client.println("ok");
      client.stop();
    } else if (isAvoid) {
      // 웹 대시보드 회피 설정: /avoid?t={threshold}&b={behavior}
      extern int avoidanceThreshold;
      extern String avoidanceBehavior;
      extern void broadcastState();
      int tVal = queryParamInt(avoidQuery, "t");
      String bVal = queryParamString(avoidQuery, "b");
      if (tVal > 0) {
        avoidanceThreshold = tVal;
      }
      if (bVal.length() > 0) {
        avoidanceBehavior = bVal;
      }
      broadcastState();
      client.println("HTTP/1.1 200 OK");
      client.println("Content-Type: text/plain");
      client.println("Access-Control-Allow-Origin: *");
      client.println("Connection: close");
      client.println();
      client.println("ok");
      client.stop();
    } else if (isGetEvents) {
      client.setTimeout(10);
      client.println("HTTP/1.1 200 OK");
      client.println("Content-Type: text/event-stream");
      client.println("Cache-Control: no-cache");
      client.println("Connection: keep-alive");
      client.println("Access-Control-Allow-Origin: *");
      client.println();
      client.println("data: --- Connected to OpenRoad Dashboard ---\n\n");
      client.flush();

      bool added = false;
      for (int i = 0; i < 4; i++) {
        if (!sseClients[i] || !sseClients[i].connected()) {
          if (sseClients[i]) sseClients[i].stop();
          sseClients[i] = client;
          added = true;
          Serial.printf("New Web Dashboard client connected to slot %d!\n", i);
          break;
        }
      }
      if (!added) {
        sseClients[0].stop();
        sseClients[0] = client;
        Serial.println("SSE slots full. Overwrote client slot 0.");
      }
      extern void broadcastState();
      broadcastState();
    } else if (isGetRoot) {
      client.println("HTTP/1.1 200 OK");
      client.println("Content-Type: text/html; charset=utf-8");
      client.println("Connection: close");
      client.println();
      client.print(dashboard_html);
      client.flush();
      client.stop();
    } else {
      client.println("HTTP/1.1 404 Not Found");
      client.println("Connection: close");
      client.println();
      client.stop();
    }
  }
}

#endif
