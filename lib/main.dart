import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'providers/robot_provider.dart';
import 'widgets/joystick_panel.dart';
import 'widgets/telemetry_dashboard.dart';
import 'widgets/camera_tracking_view.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 모든 기기에서 가로모드로만 동작 (조종 UI가 가로 기준으로 설계됨)
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(const ProviderScope(child: OpenRoadApp()));
}

class OpenRoadApp extends StatelessWidget {
  const OpenRoadApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OpenRoad Dashboard',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0D1117),
        textTheme: ThemeData.dark().textTheme.apply(fontFamily: 'Pretendard'),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF1F6FEB),
          secondary: Color(0xFF58A6FF),
          surface: Color(0xFF161B22),
        ),
      ),
      home: const DashboardScreen(),
    );
  }
}

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  bool _permissionsGranted = false;
  bool _portraitLocked = false; // false = 가로 고정(기본), true = 세로 고정

  // 가로 <-> 세로 방향 고정 전환. 레이아웃은 MediaQuery.orientation에 따라 자동으로 바뀜.
  void _toggleOrientation() {
    setState(() => _portraitLocked = !_portraitLocked);
    SystemChrome.setPreferredOrientations(
      _portraitLocked
          ? [DeviceOrientation.portraitUp]
          : [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    );
  }

  @override
  void initState() {
    super.initState();
    _requestPermissions();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref
          .read(systemLogsProvider.notifier)
          .addLog("Ready for Bluetooth connection.");

      ref.listenManual(connectionStateProvider, (previous, next) {
        if (next.hasValue) {
          final stateName = next.value.toString().split('.').last;
          ref
              .read(systemLogsProvider.notifier)
              .addLog("Bluetooth status changed to: $stateName");
        }
      });
      ref.listenManual(controlProvider, (previous, next) {
        if (previous != null) {
          if (next.tiltControlEnabled != previous.tiltControlEnabled) {
            ref
                .read(systemLogsProvider.notifier)
                .addLog(
                  "Mode: ${next.tiltControlEnabled ? 'TILT ON' : 'TILT OFF'}",
                );
          }
          if (next.autoDriveEnabled != previous.autoDriveEnabled) {
            ref
                .read(systemLogsProvider.notifier)
                .addLog(
                  "Mode: ${next.autoDriveEnabled ? 'AUTO ON' : 'AUTO OFF'}",
                );
          }
          if (next.yoloTrackingEnabled != previous.yoloTrackingEnabled) {
            ref
                .read(systemLogsProvider.notifier)
                .addLog(
                  "Mode: ${next.yoloTrackingEnabled ? 'AI ON' : 'AI OFF'}",
                );
          }
        }
      });
    });
  }

  Future<void> _requestPermissions() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      setState(() {
        _permissionsGranted = true;
      });
      return;
    }

    final List<Permission> permissions = [];
    if (defaultTargetPlatform == TargetPlatform.android) {
      permissions.addAll([
        Permission.bluetooth,
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.location,
        Permission.camera,
      ]);
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      permissions.addAll([
        Permission.bluetooth,
        Permission.location,
        Permission.camera,
      ]);
    }

    Map<Permission, PermissionStatus> statuses = await permissions.request();

    setState(() {
      _permissionsGranted = statuses.values.every((status) => status.isGranted);
    });
  }

  void _showScanDialog() {
    showDialog(context: context, builder: (context) => const BleScanDialog());
  }

  // 시스템 로그를 다이얼로그로 표시 (운전 화면에선 숨겨서 공간 확보)
  void _showLogDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: const Color(0xFF161B22),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(width: 560, child: _buildLogConsole()),
        ),
      ),
    );
  }

  // 운전 화면 본체. 방향에 따라 가로(Row)/세로(Column) 배치를 자동 선택.
  // 조이스틱/카메라는 스크롤 밖에 두어 조이스틱 드래그가 스크롤로 먹히지 않게 함.
  Widget _buildDrivingBody(bool yoloOn, Orientation orientation) {
    final mainControl = Center(
      child: yoloOn
          ? const CameraTrackingView()
          : const FittedBox(fit: BoxFit.scaleDown, child: JoystickPanel()),
    );

    if (orientation == Orientation.portrait) {
      // 세로: 위=조이스틱/카메라(크게), 아래=센서 막대 + 모드 토글
      return Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          children: [
            Expanded(child: mainControl),
            const SizedBox(height: 12),
            const TelemetryDashboard(),
            const SizedBox(height: 12),
            const ControlButtonsGrid(),
          ],
        ),
      );
    }

    // 가로: 왼쪽=조이스틱/카메라, 오른쪽=센서 막대 + 모드 토글
    // 오른쪽도 왼쪽 조이스틱과 동일한 특성(가운데 정렬 + 고정폭 480 + 화면에 맞춰 scaleDown)으로 통일
    return Padding(
      padding: const EdgeInsets.all(12.0),
      child: Row(
        children: [
          Expanded(flex: 6, child: mainControl),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                  width: 480,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      TelemetryDashboard(),
                      SizedBox(height: 12),
                      ControlButtonsGrid(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final connectionState =
        ref.watch(connectionStateProvider).value ??
        BluetoothConnectionState.disconnected;
    final isConnected = connectionState == BluetoothConnectionState.connected;
    final telemetry = ref.watch(telemetryProvider);
    // AI 추종 ON일 때만 왼쪽 큰 영역을 카메라로, 평소엔 조이스틱으로 표시
    final yoloOn = ref.watch(
      controlProvider.select((s) => s.yoloTrackingEnabled),
    );

    final double topPadding = MediaQuery.of(context).padding.top;
    final bool isPortrait =
        MediaQuery.of(context).orientation == Orientation.portrait;

    // Define connection status texts & colors matching HTML dashboard
    late final String statusText;
    late final Color statusBg;
    if (telemetry.otaActive) {
      statusText = 'OTA UPLOADING';
      statusBg = const Color(0xFFD29922);
    } else if (isConnected) {
      statusText = 'CONNECTED';
      statusBg = const Color(0xFF238636);
    } else if (connectionState == BluetoothConnectionState.connecting) {
      statusText = 'CONNECTING';
      statusBg = const Color(0xFFDA3637);
    } else {
      statusText = 'DISCONNECTED';
      statusBg = const Color(0xFFDA3637);
    }

    return Scaffold(
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(60 + topPadding),
        child: Container(
          decoration: const BoxDecoration(
            color: Color(0xFF0D1117),
            border: Border(
              bottom: BorderSide(color: Color(0xFF21262D), width: 1),
            ),
          ),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 10.0,
              ),
              child: Row(
                children: [
                  // 세로 모드에선 폭이 좁아 'Dashboard'를 빼서 오버플로우 방지.
                  // Expanded로 남는 공간을 모두 차지해 뒤 버튼들이 오른쪽 끝에 붙게 함.
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        isPortrait ? '🚗 OpenRoad' : '🚗 OpenRoad Dashboard',
                        maxLines: 1,
                        style: TextStyle(
                          color: const Color(0xFF58A6FF),
                          fontSize: isPortrait ? 16 : 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // OTA Badges (Error, Last Duration)
                  if (telemetry.otaError != null)
                    GestureDetector(
                      onTap: () => ref
                          .read(telemetryProvider.notifier)
                          .dismissOtaBanner(),
                      child: Container(
                        margin: const EdgeInsets.only(right: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDA3637),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'OTA ERROR ${telemetry.otaError} ✕',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    )
                  else if (telemetry.lastOtaDurationSec != null &&
                      telemetry.lastOtaDurationSec! > 0)
                    Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF21262D),
                        border: Border.all(color: const Color(0xFF30363D)),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        'Last OTA: ${telemetry.lastOtaDurationSec!.toStringAsFixed(2)}s',
                        style: const TextStyle(
                          color: Color(0xFF8B949E),
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),

                  // 화면 방향(가로/세로) 고정 전환 — 콘솔 버튼 왼쪽
                  IconButton(
                    icon: Icon(
                      _portraitLocked
                          ? Icons.stay_current_landscape
                          : Icons.stay_current_portrait,
                      color: const Color(0xFF8B949E),
                      size: 20,
                    ),
                    onPressed: _toggleOrientation,
                    tooltip: _portraitLocked ? '가로로 전환' : '세로로 전환',
                    constraints: const BoxConstraints(),
                    padding: EdgeInsets.zero,
                  ),
                  const SizedBox(width: 12),

                  // 시스템 로그 (다이얼로그) — 연결 시에만 노출해 화면을 깔끔하게 유지
                  if (isConnected) ...[
                    IconButton(
                      icon: const Icon(
                        Icons.terminal,
                        color: Color(0xFF8B949E),
                        size: 20,
                      ),
                      onPressed: () => _showLogDialog(context),
                      tooltip: 'System Log',
                      constraints: const BoxConstraints(),
                      padding: EdgeInsets.zero,
                    ),
                    const SizedBox(width: 12),
                  ],

                  // Connection status badge
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: statusBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      statusText,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),

                  // BLE Connection button
                  if (isConnected)
                    IconButton(
                      icon: const Icon(
                        Icons.link_off,
                        color: Colors.white70,
                        size: 20,
                      ),
                      onPressed: () =>
                          ref.read(robotBleServiceProvider).disconnect(),
                      tooltip: 'Disconnect',
                      constraints: const BoxConstraints(),
                      padding: EdgeInsets.zero,
                    )
                  else if (telemetry.otaActive)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF161B22),
                        border: Border.all(color: const Color(0xFFD29922)),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '${telemetry.otaPercent}%',
                        style: const TextStyle(
                          color: Color(0xFFD29922),
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    )
                  else
                    IconButton(
                      icon: const Icon(
                        Icons.bluetooth,
                        color: Color(0xFF58A6FF),
                        size: 20,
                      ),
                      onPressed: _permissionsGranted
                          ? _showScanDialog
                          : _requestPermissions,
                      tooltip: 'Connect Device',
                      constraints: const BoxConstraints(),
                      padding: EdgeInsets.zero,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      body: Stack(
        children: [
          // Stack 안에서 SingleChildScrollView에 정상 제약을 주기 위해 Positioned.fill 사용.
          // (Expanded는 Flex(Row/Column) 전용이라 Stack의 직접 자식으로 쓰면
          //  "Incorrect use of ParentDataWidget" 예외로 레이아웃이 실패 -> 흰 화면이 됨)
          Positioned.fill(
            child: !_permissionsGranted
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.security,
                          size: 64,
                          color: Colors.amber,
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Bluetooth & Location permissions are required',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton(
                          onPressed: _requestPermissions,
                          child: const Text('Grant Permissions'),
                        ),
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: () {
                            setState(() {
                              _permissionsGranted = true;
                            });
                          },
                          child: const Text(
                            'Skip & Enter Dashboard (Bypass)',
                            style: TextStyle(
                              color: Color(0xFF58A6FF),
                              fontWeight: FontWeight.bold,
                              decoration: TextDecoration.underline,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : !isConnected
                // 미연결: 안내 화면 (조이스틱 없음 → 스크롤 무관)
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16.0),
                      child: _PlaceholderPanel(
                        message:
                            'Connect to the robot using the Bluetooth icon above to begin control.',
                      ),
                    ),
                  )
                // ===== 운전 레이아웃 (가로=Row / 세로=Column, 방향에 따라 자동 전환) =====
                // 조이스틱은 스크롤뷰 밖 FittedBox에 두어 드래그가 페이지 스크롤로 먹히지 않게 함.
                : _buildDrivingBody(yoloOn, MediaQuery.of(context).orientation),
          ),
          // Full screen OTA uploading overlay
          if (telemetry.otaActive)
            Positioned.fill(
              child: Container(
                color: const Color(0xCC0E1117),
                child: Center(
                  child: Container(
                    width: 300,
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: const Color(0xFF161B22),
                      border: Border.all(color: const Color(0xFF30363D)),
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: const [
                        BoxShadow(
                          color: Colors.black45,
                          blurRadius: 20,
                          offset: Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 42,
                          height: 42,
                          child: CircularProgressIndicator(
                            strokeWidth: 4,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Color(0xFF58A6FF),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'OTA Uploading...',
                          style: TextStyle(
                            color: Color(0xFFC9D1D9),
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          '대시보드와 제어 버튼이 잠시 비활성화됩니다.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Color(0xFF8B949E),
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 20),
                        // Progress bar with gradient track
                        Column(
                          children: [
                            Container(
                              height: 8,
                              width: double.infinity,
                              decoration: BoxDecoration(
                                color: const Color(0xFF30363D),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: telemetry.otaPercent / 100.0,
                                child: Container(
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      colors: [
                                        Color(0xFF58A6FF),
                                        Color(0xFF7EE787),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${telemetry.otaPercent}%',
                              style: const TextStyle(
                                color: Color(0xFFC9D1D9),
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLogConsole() {
    final logs = ref.watch(systemLogsProvider);
    return Container(
      width: double.infinity,
      height: 200,
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        border: Border.all(color: const Color(0xFF30363D)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.terminal, color: Color(0xFF8B949E), size: 16),
              const SizedBox(width: 8),
              const Text(
                'SYSTEM LOG CONSOLE',
                style: TextStyle(
                  color: Color(0xFF8B949E),
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final text = logs.join('\n');
                  await Clipboard.setData(ClipboardData(text: text));
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('Logs copied to clipboard!'),
                      duration: Duration(seconds: 1),
                      backgroundColor: Color(0xFF161B22),
                    ),
                  );
                },
                child: const Text(
                  'Copy',
                  style: TextStyle(
                    color: Color(0xFF58A6FF),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              GestureDetector(
                onTap: () {
                  ref.read(systemLogsProvider.notifier).clear();
                },
                child: const Text(
                  'Clear',
                  style: TextStyle(
                    color: Color(0xFF58A6FF),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF0D1117),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFF21262D)),
              ),
              child: ListView.builder(
                reverse: true,
                itemCount: logs.length,
                itemBuilder: (context, index) {
                  final log = logs[logs.length - 1 - index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2.0),
                    child: Text(
                      log,
                      style: TextStyle(
                        color: log.contains('ERR')
                            ? const Color(0xFFDA3637)
                            : const Color(0xFF3FB950),
                        fontFamily: 'Courier',
                        fontSize: 11,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlaceholderPanel extends StatelessWidget {
  final String message;
  const _PlaceholderPanel({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 350,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF30363D)),
      ),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.bluetooth_searching, size: 64, color: Colors.blue),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.grey, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}

class BleScanDialog extends ConsumerStatefulWidget {
  const BleScanDialog({super.key});

  @override
  ConsumerState<BleScanDialog> createState() => _BleScanDialogState();
}

class _BleScanDialogState extends ConsumerState<BleScanDialog> {
  @override
  void initState() {
    super.initState();
    // Start scanning when dialog opens
    ref.read(robotBleServiceProvider).scanForRobots();
  }

  @override
  void deactivate() {
    ref.read(robotBleServiceProvider).stopScan();
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) {
    final bleService = ref.watch(robotBleServiceProvider);

    return AlertDialog(
      title: const Text('Scan & Connect Robot'),
      backgroundColor: const Color(0xFF161B22),
      content: SizedBox(
        width: double.maxFinite,
        height: 300,
        child: StreamBuilder<List<ScanResult>>(
          stream: FlutterBluePlus.scanResults,
          builder: (context, snapshot) {
            final results = snapshot.data ?? [];
            final robotDevices = results
                .where((r) => r.device.platformName.isNotEmpty)
                .toList();

            if (robotDevices.isEmpty) {
              return const Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 16),
                    Text(
                      'Searching for OpenRoad devices...',
                      style: TextStyle(color: Colors.grey),
                    ),
                  ],
                ),
              );
            }

            return ListView.builder(
              itemCount: robotDevices.length,
              itemBuilder: (context, index) {
                final device = robotDevices[index].device;
                return ListTile(
                  leading: const Icon(Icons.bluetooth, color: Colors.blue),
                  title: Text(device.platformName),
                  subtitle: Text(device.remoteId.toString()),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    Navigator.of(context).pop();
                    try {
                      await bleService.connect(device);
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Failed to connect: $e')),
                        );
                      }
                    }
                  },
                );
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
