import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class BleProvider with ChangeNotifier {
  static const String deviceNamePrefix = "ESP-NRF";

  static const String svcDataUUIDFragment = "1234";
  static const String chrDataUUIDFragment = "5678";

  static const String svcConfigUUIDFragment = "abcd";
  static const String chrConfigUUIDFragment = "ef01";

  BluetoothDevice? connectedDevice;
  bool isScanning = false;
  bool isConnected = false;

  /// Devices found during last scan (cleared at each scan start)
  List<ScanResult> foundDevices = [];

  /// Real-time channel data: channel ID -> List of R values
  Map<int, List<double>> channelData = {};

  /// Received JSON log (newest last, capped at 200 entries)
  final List<String> logs = [];

  final StreamController<Map<int, List<double>>> _dataStreamController =
      StreamController<Map<int, List<double>>>.broadcast();
  Stream<Map<int, List<double>>> get dataStream => _dataStreamController.stream;

  final StreamController<List<String>> _logStreamController =
      StreamController<List<String>>.broadcast();
  Stream<List<String>> get logStream => _logStreamController.stream;

  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<List<int>>? _charSub;
  StreamSubscription<List<ScanResult>>? _scanSub;

  /// Scan for ESP-NRF devices and populate [foundDevices].
  /// Does NOT auto-connect — caller shows a picker and calls [connectTo].
  Future<void> startScan() async {
    isScanning = true;
    foundDevices = [];
    notifyListeners();

    if (FlutterBluePlus.isScanningNow) {
      await FlutterBluePlus.stopScan();
    }

    _scanSub?.cancel();
    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      bool changed = false;
      for (final r in results) {
        final name = r.device.platformName.isNotEmpty
            ? r.device.platformName
            : r.device.advName;
        if (name.toUpperCase().startsWith(deviceNamePrefix)) {
          final alreadyFound =
              foundDevices.any((e) => e.device.remoteId == r.device.remoteId);
          if (!alreadyFound) {
            foundDevices.add(r);
            changed = true;
          }
        }
      }
      if (changed) notifyListeners();
    });

    await FlutterBluePlus.startScan(timeout: const Duration(seconds: 10));

    isScanning = false;
    notifyListeners();
  }

  /// Connect to a specific device chosen by the user, negotiate MTU,
  /// then discover services and subscribe to data notifications.
  Future<void> connectTo(BluetoothDevice device) async {
    try {
      await device.connect(license: License.free);
      connectedDevice = device;
      isConnected = true;
      notifyListeners();

      _connSub?.cancel();
      _connSub = device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected) {
          isConnected = false;
          connectedDevice = null;
          _charSub?.cancel();
          notifyListeners();
        }
      });

      // Negotiate a large MTU so JSON packets (~270 bytes) fit in one notification
      final negotiatedMtu = await device.requestMtu(512);
      debugPrint("Negotiated MTU: $negotiatedMtu");

      await Future.delayed(const Duration(milliseconds: 300));
      await _discoverAndSubscribe(device);
    } catch (e) {
      debugPrint("Connection error: $e");
    }
  }

  Future<void> _discoverAndSubscribe(BluetoothDevice device) async {
    try {
      final services = await device.discoverServices();
      for (final service in services) {
        final svcUuid = service.uuid.toString().toLowerCase();
        if (svcUuid.contains(svcDataUUIDFragment)) {
          for (final char in service.characteristics) {
            if (char.uuid
                .toString()
                .toLowerCase()
                .contains(chrDataUUIDFragment)) {
              await char.setNotifyValue(true);
              _charSub?.cancel();
              _charSub = char.lastValueStream.listen((value) {
                if (value.isNotEmpty) {
                  _parseJsonPacket(utf8.decode(value, allowMalformed: true));
                }
              });
            }
          }
        }
      }
    } catch (e) {
      debugPrint("Discover services error: $e");
    }
  }

  /// Parse a JSON packet of the form:
  ///   {"channel":N,"page":N,"res":[f0,f1,...,f19]}
  void _parseJsonPacket(String jsonStr) {
    try {
      final map = jsonDecode(jsonStr) as Map<String, dynamic>;
      final int channel = (map['channel'] as num).toInt();
      final List<double> res =
          (map['res'] as List).map((v) => (v as num).toDouble()).toList();

      channelData.putIfAbsent(channel, () => []).addAll(res);
      final chList = channelData[channel]!;
      if (chList.length > 200) {
        chList.removeRange(0, chList.length - 200);
      }

      logs.add(jsonStr);
      if (logs.length > 200) logs.removeAt(0);
      _logStreamController.add(List.unmodifiable(logs));

      _dataStreamController.add(channelData);
    } catch (e) {
      debugPrint("JSON parse error: $e | raw: $jsonStr");
    }
  }

  void clearLogs() {
    logs.clear();
    _logStreamController.add([]);
  }

  Future<bool> sendConfig(
      String ssid, String pw, String mqtt, List<int> mac,
      {bool mqttEnabled = true}) async {
    if (connectedDevice == null || !isConnected) return false;

    try {
      final services = await connectedDevice!.discoverServices();
      for (final service in services) {
        if (service.uuid
            .toString()
            .toLowerCase()
            .contains(svcConfigUUIDFragment)) {
          for (final char in service.characteristics) {
            if (char.uuid
                .toString()
                .toLowerCase()
                .contains(chrConfigUUIDFragment)) {
              final payload = jsonEncode({
                'ssid': ssid,
                'pw': pw,
                'mqtt': mqtt,
                'mac': mac,
                'mqtt_enabled': mqttEnabled,
              });
              await char.write(utf8.encode(payload), withoutResponse: false);
              return true;
            }
          }
        }
      }
    } catch (e) {
      debugPrint("Send config error: $e");
    }
    return false;
  }

  void disconnect() {
    connectedDevice?.disconnect();
    isConnected = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _connSub?.cancel();
    _charSub?.cancel();
    _scanSub?.cancel();
    _dataStreamController.close();
    _logStreamController.close();
    super.dispose();
  }
}
