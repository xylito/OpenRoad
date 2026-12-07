# OpenRoad

ESP32 로봇카를 스마트폰으로 조종하는 Flutter 앱과 펌웨어입니다.
App Store / Google Play에 `com.doroland.openroad` 로 배포되어 있습니다.

- **조종**: BLE 전용. 앱과 로봇 사이 통신은 BLE만 사용합니다.
- **WiFi**: 개발자용. 웹 대시보드(80), 텔넷 로그(23), 무선 펌웨어 업로드(OTA, 3232)에만 씁니다. 공유기가 없어도 조종은 됩니다.

## 구조

```
lib/                         Flutter 앱
  services/robot_ble_service.dart   BLE 연결·프로토콜
  providers/robot_provider.dart     상태 관리 (Riverpod)
  widgets/joystick_panel.dart       조이스틱, 기울기 조종, 자율주행(회피) 로직
  widgets/camera_tracking_view.dart 카메라 사람 추적 (ML Kit Pose)
firmware/openroad_firmware/  ESP32 Arduino 펌웨어
  ble_service.h   BLE 서비스 (앱 프로토콜과 동일)
  wifi_sta.h      공유기 접속 + OTA (기본 사용)
  wifi_ap.h       핫스팟 모드 + OTA (선택, .ino에서 include 교체)
  secrets.h       WiFi 비밀번호 (git 제외, 직접 생성)
```

## 앱 빌드

버전은 `pubspec.yaml` 의 `version:` 하나로 관리합니다. 스토어에 올릴 때마다 `+` 뒤 빌드 번호를 올려야 합니다.

```bash
flutter pub get
flutter test
```

**Android**: `android/key.properties.example` 을 `android/key.properties` 로 복사해 업로드 키 정보를 채운 뒤 빌드합니다. 파일이 없으면 debug 키로 서명됩니다.

```bash
flutter build appbundle --release
```

**iOS**: 정식(비베타) Xcode로 빌드해야 합니다. 베타 SDK로 만든 빌드는 App Store에서 거부됩니다. 결과물 `build/ios/ipa/OpenRoad.ipa` 는 Transporter 앱으로 업로드합니다.

```bash
flutter clean && flutter pub get && flutter build ipa --release
```

## 펌웨어 빌드

1. `secrets.h.example` 을 `secrets.h` 로 복사해 WiFi 정보를 채웁니다.
2. 컴파일합니다. 필요한 라이브러리는 `firmware/arduino_user/libraries` 에 들어 있고, 스케치 폴더의 `arduino-cli.yaml` 이 이를 절대 경로로 가리키므로, 다른 PC에서는 경로를 바꿔야 합니다.

```bash
cd firmware/openroad_firmware
arduino-cli compile --fqbn esp32:esp32:esp32:PartitionScheme=min_spiffs .
```

업로드는 USB(`arduino-cli upload -p <포트>`)나 OTA(포트 3232)로 합니다.
