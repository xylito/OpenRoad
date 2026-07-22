import 'dart:async';
import 'dart:convert';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class RobotBleService {
  // 서비스/RX UUID는 safari_skrr(DOROLAND SAFARI DRIVE)와 동일하게 맞춤.
  // TX(Notify)는 safari_skrr에 대응 캐릭터리스틱이 없어 기존 OpenRoad 값을 유지.
  static const String serviceUuid = "4fafc201-1fb5-459e-8fcc-c5c9c331914b";
  static const String charUuidRx = "beb5483e-36e1-4688-b7f5-ea07361b26a8"; // Write
  static const String charUuidTx = "9bf1103b-834c-47cf-b149-c9e4bcf778a7"; // Notify

  BluetoothDevice? targetDevice;
  BluetoothCharacteristic? rxChar;
  BluetoothCharacteristic? txChar;
  StreamSubscription<List<int>>? txSubscription;
  StreamSubscription<BluetoothConnectionState>? _connStateSubscription;

  final _connectionController = StreamController<BluetoothConnectionState>.broadcast();
  final _telemetryController = StreamController<String>.broadcast();

  Stream<BluetoothConnectionState> get connectionStateStream => _connectionController.stream;
  Stream<String> get telemetryStream => _telemetryController.stream;

  BluetoothConnectionState _currentState = BluetoothConnectionState.disconnected;
  BluetoothConnectionState get currentState => _currentState;

  // Reconnection state
  bool _userInitiatedDisconnect = false;
  Timer? _reconnectTimer;

  RobotBleService() {
    // Listen to adapter state or device connection changes if needed
  }

  // Scan for OpenRoad/DORO BLE device
  Future<Stream<List<ScanResult>>> scanForRobots() async {
    if (await FlutterBluePlus.isSupported) {
      await FlutterBluePlus.adapterState
          .where((s) => s == BluetoothAdapterState.on)
          .first
          .timeout(const Duration(seconds: 5), onTimeout: () => BluetoothAdapterState.on);
    }
    await FlutterBluePlus.startScan(
      timeout: const Duration(seconds: 15),
    );
    return FlutterBluePlus.scanResults;
  }

  Future<void> stopScan() async {
    await FlutterBluePlus.stopScan();
  }

  // Connect to the device
  Future<void> connect(BluetoothDevice device) async {
    targetDevice = device;
    _userInitiatedDisconnect = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;

    // Cancel old subscription if any
    await _connStateSubscription?.cancel();
    
    // Listen to connection state changes
    _connStateSubscription = device.connectionState.listen((state) {
      _currentState = state;
      _connectionController.add(state);
      if (state == BluetoothConnectionState.disconnected) {
        cleanup();
        if (!_userInitiatedDisconnect) {
          _tryAutoReconnect();
        }
      }
    });

    try {
      await device.connect(autoConnect: false).timeout(const Duration(seconds: 5));
    } catch (_) {
      // Connect call might throw if already connecting/connected, which is fine
    }
    
    List<BluetoothService> services = await device.discoverServices();
    for (var service in services) {
      if (service.uuid.toString().toLowerCase() == serviceUuid) {
        for (var char in service.characteristics) {
          if (char.uuid.toString().toLowerCase() == charUuidRx) {
            rxChar = char;
          }
          if (char.uuid.toString().toLowerCase() == charUuidTx) {
            txChar = char;
            await txChar!.setNotifyValue(true);
            txSubscription = txChar!.lastValueStream.listen((rawData) {
              final message = utf8.decode(rawData).trim();
              if (message.isNotEmpty) {
                _telemetryController.add(message);
              }
            });
          }
        }
      }
    }
  }

  // Disconnect
  Future<void> disconnect() async {
    _userInitiatedDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _connStateSubscription?.cancel();
    _connStateSubscription = null;
    
    if (targetDevice != null) {
      try {
        await targetDevice!.disconnect();
      } catch (_) {}
    }
    cleanup();
  }

  void _tryAutoReconnect() {
    _reconnectTimer?.cancel();
    // Try reconnecting every 3 seconds
    _reconnectTimer = Timer.periodic(const Duration(seconds: 3), (timer) async {
      if (targetDevice == null || _userInitiatedDisconnect) {
        timer.cancel();
        return;
      }
      if (_currentState == BluetoothConnectionState.connected) {
        timer.cancel();
        return;
      }
      try {
        await connect(targetDevice!);
        timer.cancel();
      } catch (_) {
        // Reconnect failed (board is still booting or out of range), will retry on next tick
      }
    });
  }

  void cleanup() {
    txSubscription?.cancel();
    txSubscription = null;
    rxChar = null;
    txChar = null;
    if (_userInitiatedDisconnect) {
      targetDevice = null;
    }
    _currentState = BluetoothConnectionState.disconnected;
    _connectionController.add(BluetoothConnectionState.disconnected);
  }

  // Send packet commands (e.g. "c200,200\n", "i1,0\n")
  Future<void> sendCommand(String command) async {
    if (rxChar != null && _currentState == BluetoothConnectionState.connected) {
      try {
        await rxChar!.write(utf8.encode("$command\n"), withoutResponse: true);
      } catch (_) {
        // Handle send errors
      }
    }
  }

  void dispose() {
    _reconnectTimer?.cancel();
    _connStateSubscription?.cancel();
    _connectionController.close();
    _telemetryController.close();
  }
}
