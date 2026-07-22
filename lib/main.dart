import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'providers/robot_provider.dart';
import 'widgets/joystick_panel.dart';
import 'widgets/telemetry_dashboard.dart';

void main() {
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
        textTheme: ThemeData.dark().textTheme.apply(
          fontFamily: 'Pretendard',
        ),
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

  @override
  void initState() {
    super.initState();
    _requestPermissions();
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

    Map<Permission, PermissionStatus> statuses = await [
      Permission.bluetooth,
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.location,
    ].request();

    setState(() {
      _permissionsGranted = statuses.values.every((status) => status.isGranted);
    });
  }

  void _showScanDialog() {
    showDialog(context: context, builder: (context) => const BleScanDialog());
  }

  @override
  Widget build(BuildContext context) {
    final connectionState =
        ref.watch(connectionStateProvider).value ??
        BluetoothConnectionState.disconnected;
    final isConnected = connectionState == BluetoothConnectionState.connected;
    final telemetry = ref.watch(telemetryProvider);
    final mediaQuery = MediaQuery.of(context);
    final isTablet = mediaQuery.size.width > 700;

    final double topPadding = MediaQuery.of(context).padding.top;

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
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
              child: Row(
                children: [
                  const Text(
                    '🚗 OpenRoad Dashboard',
                    style: TextStyle(
                      color: Color(0xFF58A6FF),
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Spacer(),
                  // OTA Badges (Error, Last Duration)
                  if (telemetry.otaError != null)
                    GestureDetector(
                      onTap: () => ref.read(telemetryProvider.notifier).dismissOtaBanner(),
                      child: Container(
                        margin: const EdgeInsets.only(right: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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
                  else if (telemetry.lastOtaDurationSec != null && telemetry.lastOtaDurationSec! > 0)
                    Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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

                  // Connection status badge
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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
                      icon: const Icon(Icons.link_off, color: Colors.white70, size: 20),
                      onPressed: () => ref.read(robotBleServiceProvider).disconnect(),
                      tooltip: 'Disconnect',
                      constraints: const BoxConstraints(),
                      padding: EdgeInsets.zero,
                    )
                  else
                    IconButton(
                      icon: const Icon(Icons.bluetooth, color: Color(0xFF58A6FF), size: 20),
                      onPressed: _permissionsGranted ? _showScanDialog : _requestPermissions,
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
          Expanded(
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
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(16.0),
                    child: isTablet
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 5,
                                child: isConnected
                                    ? const JoystickPanel()
                                    : const _PlaceholderPanel(
                                        message:
                                            'Connect to the robot using the Bluetooth icon above to begin control.',
                                      ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                flex: 6,
                                child: const TelemetryDashboard(),
                              ),
                            ],
                          )
                        : Column(
                            children: [
                              if (isConnected) ...[
                                const JoystickPanel(),
                                const SizedBox(height: 16),
                              ] else ...[
                                const _PlaceholderPanel(
                                  message:
                                      'Connect to the robot using the Bluetooth icon above to begin control.',
                                ),
                                const SizedBox(height: 16),
                              ],
                              const TelemetryDashboard(),
                            ],
                          ),
                  ),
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
                            valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF58A6FF)),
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
                                      colors: [Color(0xFF58A6FF), Color(0xFF7EE787)],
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
