import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/robot_provider.dart';

class TelemetryDashboard extends ConsumerWidget {
  const TelemetryDashboard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final telemetry = ref.watch(telemetryProvider);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        border: Border.all(color: const Color(0xFF30363D)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'SENSORS',
            style: TextStyle(
              color: Color(0xFF8B949E),
              fontSize: 13,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 15),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              // Distance Sensor
              _buildVerticalSensorBar(
                label: 'DISTANCE',
                valueText: '${telemetry.distance} cm',
                fillPercent: (telemetry.distance / 400.0).clamp(0.0, 1.0),
              ),
              // RPM Left
              _buildVerticalSensorBar(
                label: 'RPM L',
                valueText: '${telemetry.rpmLeft.toInt()}',
                fillPercent: (telemetry.rpmLeft.abs() / 300.0).clamp(0.0, 1.0),
              ),
              // RPM Right
              _buildVerticalSensorBar(
                label: 'RPM R',
                valueText: '${telemetry.rpmRight.toInt()}',
                fillPercent: (telemetry.rpmRight.abs() / 300.0).clamp(0.0, 1.0),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVerticalSensorBar({
    required String label,
    required String valueText,
    required double fillPercent,
  }) {
    return Column(
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFF8B949E),
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: 30,
          height: 95,
          decoration: BoxDecoration(
            color: const Color(0xFF21262D),
            border: Border.all(color: const Color(0xFF30363D)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              FractionallySizedBox(
                heightFactor: fillPercent,
                widthFactor: 1.0,
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF58A6FF),
                    borderRadius: BorderRadius.circular(5),
                    boxShadow: const [
                      BoxShadow(color: Color(0x8058A6FF), blurRadius: 8),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          valueText,
          style: const TextStyle(
            color: Color(0xFF58A6FF),
            fontWeight: FontWeight.bold,
            fontFamily: 'Courier',
            fontSize: 14,
          ),
        ),
      ],
    );
  }
}

class ControlButtonsGrid extends ConsumerWidget {
  const ControlButtonsGrid({super.key});

  void _showSettingsModal(
    BuildContext context,
    WidgetRef ref,
    ControlState controlState,
  ) {
    int tempDistance = controlState.thresholdDistance;
    String tempBehavior = controlState.avoidanceBehavior;
    double tempYoloArea = controlState.yoloTargetArea;
    double tempYoloConf = controlState.yoloMinConfidence;

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF161B22),
              // 가로 화면에서 세로 여백을 줄여 컴팩트하게
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 40,
                vertical: 20,
              ),
              titlePadding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
              contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
              actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
              title: const Text(
                '⚙️ 로봇 조종 설정',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
              content: SizedBox(
                width: 680,
                child: SingleChildScrollView(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // LEFT: 자율 주행 회피 설정
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '🤖 자율 주행 회피 설정',
                              style: TextStyle(
                                color: Color(0xFF58A6FF),
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const Divider(color: Color(0xFF30363D)),
                            const SizedBox(height: 8),
                            Text(
                              '장애물 감지 거리: $tempDistance cm',
                              style: const TextStyle(
                                color: Colors.grey,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Slider(
                              value: tempDistance.toDouble(),
                              min: 10,
                              max: 100,
                              divisions: 18,
                              activeColor: const Color(0xFF58A6FF),
                              inactiveColor: Colors.white10,
                              onChanged: (val) {
                                setModalState(() {
                                  tempDistance = val.round();
                                });
                              },
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              '장애물 회피 동작',
                              style: TextStyle(
                                color: Colors.grey,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<String>(
                              dropdownColor: const Color(0xFF161B22),
                              style: const TextStyle(color: Colors.white),
                              initialValue: tempBehavior,
                              isExpanded: true,
                              decoration: InputDecoration(
                                enabledBorder: OutlineInputBorder(
                                  borderSide: const BorderSide(
                                    color: Color(0xFF30363D),
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderSide: const BorderSide(
                                    color: Color(0xFF58A6FF),
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'Reverse',
                                  child: Text(
                                    '후진 (Reverse)',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'Left',
                                  child: Text(
                                    '좌회전 (Turn Left)',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'Right',
                                  child: Text(
                                    '우회전 (Turn Right)',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: 'Random',
                                  child: Text(
                                    '무작위 (Random)',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                ),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setModalState(() {
                                    tempBehavior = val;
                                  });
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 24),
                      // RIGHT: AI 사람 추종 설정
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '📷 AI 사람 추종 설정',
                              style: TextStyle(
                                color: Color(0xFF58A6FF),
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const Divider(color: Color(0xFF30363D)),
                            const SizedBox(height: 8),
                            Text(
                              '목표 유지 크기(거리): ${(tempYoloArea * 100).toInt()}%',
                              style: const TextStyle(
                                color: Colors.grey,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Slider(
                              value: tempYoloArea,
                              min: 0.05,
                              max: 0.6,
                              divisions: 11,
                              activeColor: const Color(0xFF58A6FF),
                              inactiveColor: Colors.white10,
                              onChanged: (val) {
                                setModalState(() {
                                  tempYoloArea = val;
                                });
                              },
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '최소 감지 신뢰도: ${(tempYoloConf * 100).toInt()}%',
                              style: const TextStyle(
                                color: Colors.grey,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Slider(
                              value: tempYoloConf,
                              min: 0.1,
                              max: 0.9,
                              divisions: 8,
                              activeColor: const Color(0xFF58A6FF),
                              inactiveColor: Colors.white10,
                              onChanged: (val) {
                                setModalState(() {
                                  tempYoloConf = val;
                                });
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('취소', style: TextStyle(color: Colors.grey)),
                ),
                TextButton(
                  onPressed: () {
                    ref
                        .read(controlProvider.notifier)
                        .updateSettings(tempDistance, tempBehavior);
                    ref
                        .read(controlProvider.notifier)
                        .updateYoloSettings(tempYoloArea, tempYoloConf);
                    Navigator.of(context).pop();
                  },
                  child: const Text(
                    '저장',
                    style: TextStyle(
                      color: Color(0xFF58A6FF),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controlState = ref.watch(controlProvider);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: _buildControlButton(
                label: controlState.tiltControlEnabled
                    ? '📱 기울기 ON'
                    : '📱 기울기 OFF',
                isActive: controlState.tiltControlEnabled,
                onPressed: () =>
                    ref.read(controlProvider.notifier).toggleTiltControl(),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildControlButton(
                label: controlState.autoDriveEnabled
                    ? '🤖 자율주행 ON'
                    : '🤖 자율주행 OFF',
                isActive: controlState.autoDriveEnabled,
                onPressed: () =>
                    ref.read(controlProvider.notifier).toggleAutoDrive(),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _buildControlButton(
                label: controlState.yoloTrackingEnabled
                    ? '📷 AI 추종 ON'
                    : '📷 AI 추종 OFF',
                isActive: controlState.yoloTrackingEnabled,
                onPressed: () =>
                    ref.read(controlProvider.notifier).toggleYoloTracking(),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildControlButton(
                label: '⚙️ 설정',
                isActive: false,
                onPressed: () => _showSettingsModal(context, ref, controlState),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildControlButton({
    required String label,
    required bool isActive,
    required VoidCallback onPressed,
  }) {
    final Color bg = isActive
        ? const Color(0xFF1F6FEB)
        : const Color(0xFF21262D);
    final Color border = isActive
        ? const Color(0xFF58A6FF)
        : const Color(0xFF30363D);
    final Color fg = isActive ? Colors.white : const Color(0xFFC9D1D9);

    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        side: BorderSide(color: border, width: 1),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        padding: const EdgeInsets.symmetric(vertical: 10),
        minimumSize: const Size(0, 0),
      ),
      child: Text(
        label,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
        textAlign: TextAlign.center,
      ),
    );
  }
}
