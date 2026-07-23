import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/robot_ble_service.dart';

// Service provider
final robotBleServiceProvider = Provider<RobotBleService>((ref) {
  final service = RobotBleService();
  ref.onDispose(() => service.dispose());
  return service;
});

// Connection state provider
final connectionStateProvider = StreamProvider<BluetoothConnectionState>((ref) {
  final service = ref.watch(robotBleServiceProvider);
  return service.connectionStateStream;
});

// Raw Telemetry stream provider
final telemetryRawStreamProvider = StreamProvider<String>((ref) {
  final service = ref.watch(robotBleServiceProvider);
  return service.telemetryStream;
});

// Telemetry state class
class TelemetryData {
  final int distance;
  final double rpmLeft;
  final double rpmRight;
  final bool ready;

  // OTA(무선 펌웨어 업데이트) 상태 — 로봇이 WiFi로 펌웨어를 받는 동안 앱이 조종을 멈추고 진행률을 보여주기 위함
  final bool otaActive;
  final int otaPercent;
  final bool otaDone; // 방금 업데이트가 성공적으로 끝났음 (사용자가 배너를 닫을 때까지 유지)
  final String? otaError;
  final double? lastOtaDurationSec;

  TelemetryData({
    this.distance = 400,
    this.rpmLeft = 0.0,
    this.rpmRight = 0.0,
    this.ready = false,
    this.otaActive = false,
    this.otaPercent = 0,
    this.otaDone = false,
    this.otaError,
    this.lastOtaDurationSec,
  });

  TelemetryData copyWith({
    int? distance,
    double? rpmLeft,
    double? rpmRight,
    bool? ready,
    bool? otaActive,
    int? otaPercent,
    bool? otaDone,
    String? otaError,
    double? lastOtaDurationSec,
  }) {
    return TelemetryData(
      distance: distance ?? this.distance,
      rpmLeft: rpmLeft ?? this.rpmLeft,
      rpmRight: rpmRight ?? this.rpmRight,
      ready: ready ?? this.ready,
      otaActive: otaActive ?? this.otaActive,
      otaPercent: otaPercent ?? this.otaPercent,
      otaDone: otaDone ?? this.otaDone,
      otaError: otaError ?? this.otaError,
      lastOtaDurationSec: lastOtaDurationSec ?? this.lastOtaDurationSec,
    );
  }
}

// Telemetry StateNotifier provider
class TelemetryNotifier extends StateNotifier<TelemetryData> {
  final Ref ref;
  ProviderSubscription? _subscription;

  TelemetryNotifier(this.ref) : super(TelemetryData()) {
    _subscription = ref.listen(telemetryRawStreamProvider, (previous, next) {
      if (next.hasValue) {
        _parseTelemetry(next.value!);
      }
    });
  }

  // |RAW| 형식의 텔레메트리 파싱: "|RAW|   24    0    0" 또는 "READY", "OTA:..."
  void _parseTelemetry(String raw) {
    if (raw.startsWith('|RAW|')) {
      final parts = raw.substring(5).trim().split(RegExp(r'\s+'));
      if (parts.length >= 3) {
        final dist = int.tryParse(parts[0]) ?? 400;
        final rpmL = double.tryParse(parts[1]) ?? 0.0;
        final rpmR = double.tryParse(parts[2]) ?? 0.0;
        state = state.copyWith(distance: dist, rpmLeft: rpmL, rpmRight: rpmR);
      }
    } else if (raw == 'READY') {
      state = state.copyWith(ready: true);
    } else if (raw.startsWith('OTA:')) {
      _parseOtaStatus(raw.substring(4));
    } else if (raw.startsWith('STATE:')) {
      _parseState(raw.substring(6));
    }
  }

  void _parseState(String payload) {
    final parts = payload.trim().split(',');
    if (parts.length >= 5) {
      final mode = parts[0];
      final threshold = int.tryParse(parts[1]) ?? 30;
      final behavior = parts[2];
      ref.read(controlProvider.notifier).syncState(
        mode: mode,
        threshold: threshold,
        behavior: behavior,
      );
    }
  }

  // OTA 상태 파싱: "START", "PROGRESS:{0-100}", "DONE:{seconds}", "ERROR:{code}", "LAST:{seconds}"
  void _parseOtaStatus(String payload) {
    if (payload == 'START') {
      // 새 업데이트가 시작됐으니 이전 완료/에러 표시는 지움 (copyWith는 null로 덮어쓸 수 없어 직접 생성)
      state = TelemetryData(
        distance: state.distance,
        rpmLeft: state.rpmLeft,
        rpmRight: state.rpmRight,
        ready: state.ready,
        otaActive: true,
        otaPercent: 0,
        otaDone: false,
        otaError: null,
        lastOtaDurationSec: state.lastOtaDurationSec,
      );
    } else if (payload.startsWith('PROGRESS:')) {
      final percent = int.tryParse(payload.substring(9)) ?? state.otaPercent;
      state = state.copyWith(otaActive: true, otaPercent: percent);
    } else if (payload.startsWith('DONE:')) {
      final seconds = double.tryParse(payload.substring(5));
      state = state.copyWith(
        otaActive: false,
        otaPercent: 100,
        otaDone: true,
        lastOtaDurationSec: seconds,
      );
    } else if (payload.startsWith('ERROR:')) {
      state = state.copyWith(otaActive: false, otaError: payload.substring(6));
    } else if (payload.startsWith('LAST:')) {
      final seconds = double.tryParse(payload.substring(5));
      state = state.copyWith(lastOtaDurationSec: seconds);
    }
  }

  // 사용자가 OTA 완료/에러 배너를 닫을 때 호출 (copyWith는 null로 되돌릴 수 없어 직접 생성)
  void dismissOtaBanner() {
    state = TelemetryData(
      distance: state.distance,
      rpmLeft: state.rpmLeft,
      rpmRight: state.rpmRight,
      ready: state.ready,
      otaActive: state.otaActive,
      otaPercent: state.otaPercent,
      otaDone: false,
      otaError: null,
      lastOtaDurationSec: state.lastOtaDurationSec,
    );
  }

  void clear() {
    state = TelemetryData();
  }

  @override
  void dispose() {
    _subscription?.close();
    super.dispose();
  }
}

final telemetryProvider =
    StateNotifierProvider<TelemetryNotifier, TelemetryData>((ref) {
      return TelemetryNotifier(ref);
    });

class ControlState {
  final bool tiltControlEnabled;
  final bool autoDriveEnabled;
  final bool yoloTrackingEnabled;
  final int thresholdDistance;
  final String avoidanceBehavior;
  final double yoloTargetArea;
  final double yoloMinConfidence;
  final double yoloKpSteer;
  final double yoloKpThrottle;

  ControlState({
    this.tiltControlEnabled = false,
    this.autoDriveEnabled = false,
    this.yoloTrackingEnabled = false,
    this.thresholdDistance = 30,
    this.avoidanceBehavior = 'Random',
    this.yoloTargetArea = 0.20,
    this.yoloMinConfidence = 0.45,
    this.yoloKpSteer = 1.2,
    this.yoloKpThrottle = 1.5,
  });

  ControlState copyWith({
    bool? tiltControlEnabled,
    bool? autoDriveEnabled,
    bool? yoloTrackingEnabled,
    int? thresholdDistance,
    String? avoidanceBehavior,
    double? yoloTargetArea,
    double? yoloMinConfidence,
    double? yoloKpSteer,
    double? yoloKpThrottle,
  }) {
    return ControlState(
      tiltControlEnabled: tiltControlEnabled ?? this.tiltControlEnabled,
      autoDriveEnabled: autoDriveEnabled ?? this.autoDriveEnabled,
      yoloTrackingEnabled: yoloTrackingEnabled ?? this.yoloTrackingEnabled,
      thresholdDistance: thresholdDistance ?? this.thresholdDistance,
      avoidanceBehavior: avoidanceBehavior ?? this.avoidanceBehavior,
      yoloTargetArea: yoloTargetArea ?? this.yoloTargetArea,
      yoloMinConfidence: yoloMinConfidence ?? this.yoloMinConfidence,
      yoloKpSteer: yoloKpSteer ?? this.yoloKpSteer,
      yoloKpThrottle: yoloKpThrottle ?? this.yoloKpThrottle,
    );
  }
}

class ControlNotifier extends StateNotifier<ControlState> {
  final Ref _ref;
  ControlNotifier(this._ref) : super(ControlState());

  void _sendModeCommand(String mode) {
    _ref.read(robotBleServiceProvider).sendCommand('|MODE| $mode');
  }

  void toggleTiltControl() {
    final nextVal = !state.tiltControlEnabled;
    state = state.copyWith(
      tiltControlEnabled: nextVal,
      autoDriveEnabled: false,
      yoloTrackingEnabled: false,
    );
    _sendModeCommand(nextVal ? 'TILT' : 'MANUAL');
  }

  void toggleAutoDrive() {
    final nextVal = !state.autoDriveEnabled;
    state = state.copyWith(
      autoDriveEnabled: nextVal,
      tiltControlEnabled: false,
      yoloTrackingEnabled: false,
    );
    _sendModeCommand(nextVal ? 'AUTO' : 'MANUAL');
  }

  void toggleYoloTracking() {
    final nextVal = !state.yoloTrackingEnabled;
    state = state.copyWith(
      yoloTrackingEnabled: nextVal,
      tiltControlEnabled: false,
      autoDriveEnabled: false,
    );
    _sendModeCommand(nextVal ? 'YOLO' : 'MANUAL');
  }

  void updateSettings(int threshold, String behavior) {
    state = state.copyWith(
      thresholdDistance: threshold,
      avoidanceBehavior: behavior,
    );
    _ref.read(robotBleServiceProvider).sendCommand('|AVOID| $threshold $behavior');
  }

  void updateYoloSettings(double targetArea, double minConfidence) {
    state = state.copyWith(
      yoloTargetArea: targetArea,
      yoloMinConfidence: minConfidence,
    );
    // Send updated avoid parameters to board as well to keep in sync
    _ref.read(robotBleServiceProvider).sendCommand('|AVOID| ${state.thresholdDistance} ${state.avoidanceBehavior}');
  }

  void syncState({required String mode, required int threshold, required String behavior}) {
    state = state.copyWith(
      tiltControlEnabled: mode == 'TILT',
      autoDriveEnabled: mode == 'AUTO',
      yoloTrackingEnabled: mode == 'YOLO',
      thresholdDistance: threshold,
      avoidanceBehavior: behavior,
    );
  }

  void disableAll() {
    state = state.copyWith(
      tiltControlEnabled: false,
      autoDriveEnabled: false,
      yoloTrackingEnabled: false,
    );
    _sendModeCommand('MANUAL');
  }
}

final controlProvider = StateNotifierProvider<ControlNotifier, ControlState>((ref) {
  return ControlNotifier(ref);
});

class SystemLogsNotifier extends StateNotifier<List<String>> {
  SystemLogsNotifier() : super(['[System] Initialized.']);

  void addLog(String log) {
    final now = DateTime.now();
    final ts = "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}";
    state = [...state, "[$ts] $log"];
  }

  void clear() {
    state = ["Console cleared."];
  }
}

final systemLogsProvider = StateNotifierProvider<SystemLogsNotifier, List<String>>((ref) {
  return SystemLogsNotifier();
});
