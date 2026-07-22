#ifndef TELNET_H
#define TELNET_H

#include <WiFi.h>

WiFiServer telnetServer(23); // Telnet 기본 포트(23)
WiFiClient telnetClient;     // debug_serial.h 에서 extern 참조하는 실제 정의

void setupTelnet() {
  telnetServer.begin();
  telnetServer.setNoDelay(true);
}

void handleTelnet() {
  WiFiClient newClient = telnetServer.accept();
  if (!newClient) {
    newClient = telnetServer.available();
  }

  if (newClient) {
    if (telnetClient) {
      telnetClient.stop();
    }
    telnetClient = newClient;
    telnetClient.setTimeout(10);
    telnetClient.println("--- Connected to OpenRoad Telnet Debug ---");
    Serial.println("New Telnet client connected!");
  }
}

#endif
