import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_joystick/flutter_joystick.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sensors_plus/sensors_plus.dart';
import '../providers/robot_provider.dart';

class JoystickPanel extends ConsumerStatefulWidget {
  const JoystickPanel({super.key});

  @override
  ConsumerState<JoystickPanel> createState() => _JoystickPanelState();
}

class _JoystickPanelState extends ConsumerState<JoystickPanel> {
  Timer? _sendTimer;
  int _motorL = 0;
  int _motorR = 0;
  bool _ledLeft = false;
  bool _ledRight = false;

  // Tilt control state variables
  StreamSubscription<AccelerometerEvent>? _accelerometerSubscription;
  double? _baselineX;
  double? _baselineY;

  // Autonomous driving state variables
  bool _isAvoiding = false;
  int _avoidanceStepsLeft = 0;
  String _activeAvoidanceAction = '';

  // 키보드 조종 (WASD / 방향키, safari_skrr와 동일한 키 배치)
  final FocusNode _focusNode = FocusNode();
  static final _forwardKeys = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.keyW,
  };
  static final _backwardKeys = {
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.keyS,
  };
  static final _leftKeys = {
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.keyA,
  };
  static final _rightKeys = {
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.keyD,
  };
  static final _movementKeys = {
    ..._forwardKeys,
    ..._backwardKeys,
    ..._leftKeys,
    ..._rightKeys,
  };

  @override
  void initState() {
    super.initState();
    // Start periodic send timer at 100ms interval (matching index.html CMD_INTERVAL)
    _sendTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      final telemetry = ref.read(telemetryProvider);
      if (telemetry.otaActive) return;

      final controlState = ref.read(controlProvider);

      // YOLO(AI 추종)는 camera_tracking_view가 직접 BLE 패킷을 보내므로 여기선 스킵.
      // 틸트는 가속도계 핸들러가 _motorL/_motorR만 갱신하고 직접 전송하지 않으므로,
      // 여기서 그 값을 그대로 전송해야 로봇이 움직인다. (이 스킵에 포함하면 아무도 안 보냄)
      if (controlState.yoloTrackingEnabled) {
        return;
      }

      if (controlState.autoDriveEnabled) {
        _runAutoDriveLogic(
          telemetry.distance,
          controlState.thresholdDistance,
          controlState.avoidanceBehavior,
        );
      }

      final bleService = ref.read(robotBleServiceProvider);
      bleService.sendCommand('|MOVE| $_motorL $_motorR');
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _focusNode.requestFocus(),
    );
  }

  void _runAutoDriveLogic(int distance, int threshold, String behavior) {
    if (_isAvoiding) {
      _avoidanceStepsLeft--;
      if (_activeAvoidanceAction == 'Reverse') {
        _motorL = -150;
        _motorR = -150;
      } else if (_activeAvoidanceAction == 'Left') {
        _motorL = -150;
        _motorR = 150;
      } else if (_activeAvoidanceAction == 'Right') {
        _motorL = 150;
        _motorR = -150;
      }

      if (_avoidanceStepsLeft <= 0) {
        _isAvoiding = false;
      }
    } else {
      if (distance <= threshold) {
        // Obstacle detected! Start avoidance
        _isAvoiding = true;
        _avoidanceStepsLeft = 8; // 800ms duration

        if (behavior == 'Random') {
          final rand = Random().nextInt(3);
          if (rand == 0) {
            _activeAvoidanceAction = 'Reverse';
          } else if (rand == 1) {
            _activeAvoidanceAction = 'Left';
          } else {
            _activeAvoidanceAction = 'Right';
          }
        } else {
          _activeAvoidanceAction = behavior;
        }

        // Apply avoidance speeds immediately
        if (_activeAvoidanceAction == 'Reverse') {
          _motorL = -150;
          _motorR = -150;
        } else if (_activeAvoidanceAction == 'Left') {
          _motorL = -150;
          _motorR = 150;
        } else if (_activeAvoidanceAction == 'Right') {
          _motorL = 150;
          _motorR = -150;
        }
      } else {
        // Path is clear, drive forward
        _motorL = 150;
        _motorR = 150;
      }
    }
  }

  @override
  void dispose() {
    _sendTimer?.cancel();
    _accelerometerSubscription?.cancel();
    _focusNode.dispose();
    super.dispose();
  }

  // 눌려있는 키 조합으로 조이스틱과 동일한 아케이드 믹싱을 계산
  void _updateMotorsFromKeys(
    bool tiltActive,
    bool autoActive,
    bool yoloActive,
  ) {
    if (tiltActive || autoActive || yoloActive)
      return; // Ignore keys in sensor modes
    double y = 0;
    double x = 0;

    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    if (_forwardKeys.any((k) => keys.contains(k))) y += 1;
    if (_backwardKeys.any((k) => keys.contains(k))) y -= 1;
    if (_rightKeys.any((k) => keys.contains(k))) x += 1;
    if (_leftKeys.any((k) => keys.contains(k))) x -= 1;

    final left = y + x;
    final right = y - x;

    setState(() {
      _motorL = (left * 255).clamp(-255, 255).round();
      _motorR = (right * 255).clamp(-255, 255).round();
    });
  }

  KeyEventResult _handleKeyEvent(
    FocusNode node,
    KeyEvent event,
    ControlState controlState,
  ) {
    // Mode toggles and LED toggles on KeyDown
    if (event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.digit1) {
        ref.read(controlProvider.notifier).toggleTiltControl();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.digit2) {
        ref.read(controlProvider.notifier).toggleAutoDrive();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.digit3) {
        ref.read(controlProvider.notifier).toggleYoloTracking();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.comma) {
        _toggleLed('left');
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.period) {
        _toggleLed('right');
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.space) {
        _emergencyStop();
        return KeyEventResult.handled;
      }
    }

    if (!_movementKeys.contains(event.logicalKey)) {
      return KeyEventResult.ignored;
    }

    // Rely on global HardwareKeyboard state. Trigger update on any key activity.
    if (event is KeyDownEvent || event is KeyUpEvent) {
      _updateMotorsFromKeys(
        controlState.tiltControlEnabled,
        controlState.autoDriveEnabled,
        controlState.yoloTrackingEnabled,
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onJoystickMove(
    StickDragDetails details,
    bool tiltActive,
    bool autoActive,
    bool yoloActive,
  ) {
    if (tiltActive || autoActive || yoloActive)
      return; // Ignore touch moves in sensor modes
    double y = -details.y;
    double x = details.x;

    // Standard arcade mix
    double left = y + x;
    double right = y - x;

    setState(() {
      _motorL = (left * 255).clamp(-255, 255).round();
      _motorR = (right * 255).clamp(-255, 255).round();
    });
  }

  void _onJoystickStop() {
    setState(() {
      _motorL = 0;
      _motorR = 0;
    });
  }

  void _toggleLed(String side) {
    setState(() {
      if (side == 'left') {
        _ledLeft = !_ledLeft;
      } else {
        _ledRight = !_ledRight;
      }
    });
    final bleService = ref.read(robotBleServiceProvider);
    bleService.sendCommand('|LED| ${_ledLeft ? 1 : 0} ${_ledRight ? 1 : 0}');
  }

  void _emergencyStop() {
    setState(() {
      _motorL = 0;
      _motorR = 0;
      _isAvoiding = false;
      _avoidanceStepsLeft = 0;
    });
    ref.read(controlProvider.notifier).disableAll();
    final bleService = ref.read(robotBleServiceProvider);
    bleService.sendCommand('|MOVE| 0 0');
  }

  void _startAccelerometer() {
    _baselineX = null;
    _baselineY = null;
    _accelerometerSubscription = accelerometerEventStream().listen((
      AccelerometerEvent event,
    ) {
      final controlState = ref.read(controlProvider);
      if (!controlState.tiltControlEnabled) return;

      // Record baseline on first reading (current phone holding angle)
      if (_baselineX == null || _baselineY == null) {
        _baselineX = event.x;
        _baselineY = event.y;
        return;
      }

      // Calculate difference from baseline
      double diffX = event.x - _baselineX!;
      double diffY = event.y - _baselineY!;

      // 가속도계 축은 기기의 '세로(natural)' 기준으로 고정되어 있어서, 가로 모드에선
      // 화면이 90도 돌아가며 전후/좌우 tilt에 대응하는 축이 스왑된다.
      // 그래서 화면 방향에 따라 throttle/steer에 쓰는 축을 바꿔줘야 정상 동작한다.
      // Map tilt to -1.0 to 1.0. 4.0 m/s^2 (about 24 deg)를 최대 제어 범위로 사용.
      final bool isPortrait =
          MediaQuery.of(context).orientation == Orientation.portrait;
      double throttle;
      double steer;
      if (isPortrait) {
        // 세로: 앞뒤 tilt=Y, 좌우 tilt=X
        throttle = -(diffY / 4.0).clamp(-1.0, 1.0);
        steer = -(diffX / 4.0).clamp(-1.0, 1.0);
      } else {
        // 가로: 앞뒤 tilt=X, 좌우 tilt=Y (기기 90도 회전)
        throttle = -(diffX / 4.0).clamp(-1.0, 1.0);
        steer = (diffY / 4.0).clamp(-1.0, 1.0);
      }

      double left = throttle + steer;
      double right = throttle - steer;

      setState(() {
        _motorL = (left * 255).clamp(-255, 255).round();
        _motorR = (right * 255).clamp(-255, 255).round();
      });
    });
  }

  void _stopAccelerometer() {
    _accelerometerSubscription?.cancel();
    _onJoystickStop();
  }

  @override
  Widget build(BuildContext context) {
    final telemetry = ref.watch(telemetryProvider);
    final otaActive = telemetry.otaActive;
    final controlState = ref.watch(controlProvider);

    // Listen to controlProvider to trigger accelerometer streams
    ref.listen<ControlState>(controlProvider, (previous, next) {
      if (next.tiltControlEnabled && !(previous?.tiltControlEnabled ?? false)) {
        _startAccelerometer();
      } else if (!next.tiltControlEnabled &&
          (previous?.tiltControlEnabled ?? false)) {
        _stopAccelerometer();
      }

      if (!next.autoDriveEnabled && (previous?.autoDriveEnabled ?? false)) {
        _onJoystickStop();
      }
    });

    // Listen to telemetryProvider to stop everything during OTA
    ref.listen<TelemetryData>(telemetryProvider, (previous, next) {
      if (next.otaActive && !(previous?.otaActive ?? false)) {
        _emergencyStop();
      }
    });

    return GestureDetector(
      onTap: () {
        _focusNode.requestFocus();
      },
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onFocusChange: (hasFocus) {
          if (!hasFocus) {
            _onJoystickStop();
          }
        },
        onKeyEvent: (node, event) => _handleKeyEvent(node, event, controlState),
        child: IgnorePointer(
          ignoring: otaActive,
          child: Opacity(
            opacity: otaActive ? 0.3 : 1.0,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 480),
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: const Color(0xFF161B22),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF30363D)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _buildButton(
                        label: '⛔ 정지',
                        isStop: true,
                        onPressed: _emergencyStop,
                      ),
                      const SizedBox(width: 8),
                      _buildButton(
                        label: '◀ 좌 LED',
                        isStop: false,
                        isActive: _ledLeft,
                        onPressed: () => _toggleLed('left'),
                      ),
                      const SizedBox(width: 8),
                      _buildButton(
                        label: '우 LED ▶',
                        isStop: false,
                        isActive: _ledRight,
                        onPressed: () => _toggleLed('right'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Center(
                    child: Container(
                      width: 180,
                      height: 180,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFF30363D),
                          width: 2,
                        ),
                        gradient: const RadialGradient(
                          colors: [Color(0x1458A6FF), Colors.transparent],
                          radius: 0.7,
                        ),
                      ),
                      child: IgnorePointer(
                        ignoring:
                            controlState.tiltControlEnabled ||
                            controlState.autoDriveEnabled ||
                            controlState.yoloTrackingEnabled,
                        child: Opacity(
                          opacity:
                              (controlState.tiltControlEnabled ||
                                  controlState.autoDriveEnabled ||
                                  controlState.yoloTrackingEnabled)
                              ? 0.3
                              : 1.0,
                          child: Joystick(
                            listener: (details) => _onJoystickMove(
                              details,
                              controlState.tiltControlEnabled,
                              controlState.autoDriveEnabled,
                              controlState.yoloTrackingEnabled,
                            ),
                            onStickDragEnd: _onJoystickStop,
                            mode: JoystickMode.all,
                            base: Container(
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.transparent,
                              ),
                            ),
                            stick: Container(
                              width: 54,
                              height: 54,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color(0xFF1F6FEB),
                                    Color(0xFF58A6FF),
                                  ],
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Color(0x661F6FEB),
                                    blurRadius: 16,
                                    offset: Offset(0, 4),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'L: $_motorL    R: $_motorR',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'Courier',
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    controlState.tiltControlEnabled
                        ? '기기를 앞/뒤/좌/우로 기울여 조종하세요'
                        : (controlState.autoDriveEnabled
                              ? '자율 주행 중... (임계치: ${controlState.thresholdDistance} cm / ${controlState.avoidanceBehavior})'
                              : (controlState.yoloTrackingEnabled
                                    ? 'AI 인물 추종 중... (인물 타겟 영역: ${(controlState.yoloTargetArea * 100).toInt()}%)'
                                    : 'WASD / 방향키 조종 · Space 정지')),
                    style: const TextStyle(
                      color: Color(0xFF8B949E),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildButton({
    required String label,
    required bool isStop,
    bool isActive = false,
    required VoidCallback onPressed,
  }) {
    final Color bg = isStop
        ? const Color(0xFFDA3637)
        : (isActive ? const Color(0xFF1F6FEB) : const Color(0xFF21262D));
    final Color border = isStop
        ? const Color(0xFFDA3637)
        : (isActive ? const Color(0xFF58A6FF) : const Color(0xFF30363D));
    final Color fg = isStop
        ? Colors.white
        : (isActive ? Colors.white : const Color(0xFFC9D1D9));

    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        side: BorderSide(color: border, width: 1),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
      child: Text(
        label,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
        textAlign: TextAlign.center,
      ),
    );
  }
}
