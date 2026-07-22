import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/robot_provider.dart';

class TelemetryDashboard extends ConsumerWidget {
  const TelemetryDashboard({super.key});

  void _showAutoDriveSettings(BuildContext context, WidgetRef ref, ControlState controlState) {
    int tempDistance = controlState.thresholdDistance;
    String tempBehavior = controlState.avoidanceBehavior;

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF161B22),
              title: const Text(
                '🤖 자율 주행 설정',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '장애물 감지 거리: $tempDistance cm',
                    style: const TextStyle(color: Colors.grey, fontSize: 13, fontWeight: FontWeight.bold),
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
                  const SizedBox(height: 16),
                  const Text(
                    '장애물 회피 동작',
                    style: TextStyle(color: Colors.grey, fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    dropdownColor: const Color(0xFF161B22),
                    style: const TextStyle(color: Colors.white),
                    value: tempBehavior,
                    decoration: InputDecoration(
                      enabledBorder: OutlineInputBorder(
                        borderSide: const BorderSide(color: Color(0xFF30363D)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderSide: const BorderSide(color: Color(0xFF58A6FF)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'Reverse', child: Text('후진 (Reverse)', style: TextStyle(color: Colors.white))),
                      DropdownMenuItem(value: 'Left', child: Text('좌회전 (Turn Left)', style: TextStyle(color: Colors.white))),
                      DropdownMenuItem(value: 'Right', child: Text('우회전 (Turn Right)', style: TextStyle(color: Colors.white))),
                      DropdownMenuItem(value: 'Random', child: Text('무작위 (Random)', style: TextStyle(color: Colors.white))),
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
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('취소', style: TextStyle(color: Colors.grey)),
                ),
                TextButton(
                  onPressed: () {
                    ref.read(controlProvider.notifier).updateSettings(tempDistance, tempBehavior);
                    Navigator.of(context).pop();
                  },
                  child: const Text('저장', style: TextStyle(color: Color(0xFF58A6FF), fontWeight: FontWeight.bold)),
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
    final telemetry = ref.watch(telemetryProvider);
    final controlState = ref.watch(controlProvider);

    return Column(
      children: [
        // Sensors Card
        Container(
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
        ),
        const SizedBox(height: 15),

        // Controls Row below Sensors Card (3 Columns)
        Row(
          children: [
            Expanded(
              child: _buildControlButton(
                label: controlState.tiltControlEnabled ? '📱 기울기 ON' : '📱 기울기 OFF',
                isActive: controlState.tiltControlEnabled,
                onPressed: () => ref.read(controlProvider.notifier).toggleTiltControl(),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildControlButton(
                label: controlState.autoDriveEnabled ? '🤖 자율주행 ON' : '🤖 자율주행 OFF',
                isActive: controlState.autoDriveEnabled,
                onPressed: () => ref.read(controlProvider.notifier).toggleAutoDrive(),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildControlButton(
                label: '⚙️ 설정',
                isActive: false,
                onPressed: () => _showAutoDriveSettings(context, ref, controlState),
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
    final Color bg = isActive ? const Color(0xFF1F6FEB) : const Color(0xFF21262D);
    final Color border = isActive ? const Color(0xFF58A6FF) : const Color(0xFF30363D);
    final Color fg = isActive ? Colors.white : const Color(0xFFC9D1D9);

    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        side: BorderSide(color: border, width: 1),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
        ),
        padding: const EdgeInsets.symmetric(vertical: 12),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 12,
        ),
        textAlign: TextAlign.center,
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
          height: 120,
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
                      BoxShadow(
                        color: Color(0x8058A6FF),
                        blurRadius: 8,
                      ),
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
