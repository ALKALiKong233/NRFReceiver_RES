import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class BleProvider with ChangeNotifier {
  static const String deviceNamePrefix = "ESP-NRF";
  // The NimBLE services UUIDs have 16-bit shorthand. Wait, FBP usually expects full 128-bit UUIDs or 16-bit expanded
  // We'll search by substring to be resilient to 16-bit UUID expansion differences.
  static const String svcDataUUIDFragment = "1234";
  static const String chrDataUUIDFragment = "5678";
  
  static const String svcConfigUUIDFragment = "abcd";
  static const String chrConfigUUIDFragment = "ef01";

  BluetoothDevice? connectedDevice;
  bool isScanning = false;
  bool isConnected = false;
  
  // Real-time channel data: channel ID -> List of R values
  Map<int, List<double>> channelData = {};
  
  // Expose stream for UI rebuild without provider rebuilds
  final StreamController<Map<int, List<double>>> _dataStreamController = StreamController<Map<int, List<double>>>.broadcast();
  Stream<Map<int, List<double>>> get dataStream => _dataStreamController.stream;

  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<List<int>>? _charSub;
  StreamSubscription<List<ScanResult>>? _scanSub;

  Future<void> scanAndConnect() async {
    isScanning = true;
    notifyListeners();
    
    // Make sure we stop existing scan
    if (FlutterBluePlus.isScanningNow) {
      await FlutterBluePlus.stopScan();
    }
    
    _scanSub?.cancel();
    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      for (ScanResult r in results) {
        String name = r.device.platformName.isEmpty ? r.device.advName : r.device.platformName;
        if (name.toUpperCase().startsWith(deviceNamePrefix)) {
          FlutterBluePlus.stopScan();
          _connectToDevice(r.device);
          break;
        }
      }
    });

    await FlutterBluePlus.startScan(timeout: const Duration(seconds: 10));
    isScanning = false;
    notifyListeners();
  }

  Future<void> _connectToDevice(BluetoothDevice device) async {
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

      // Give connection time to settle
      await Future.delayed(const Duration(milliseconds: 500));
      await _discoverAndSubscribe(device);
      
    } catch (e) {
      debugPrint("Connection error: \$e");
    }
  }

  Future<void> _discoverAndSubscribe(BluetoothDevice device) async {
    try {
      List<BluetoothService> services = await device.discoverServices();
      for (var service in services) {
        String svcUuid = service.uuid.toString().toLowerCase();
        // Look for Data Service (0x1234)
        if (svcUuid.contains(svcDataUUIDFragment)) {
          for (var char in service.characteristics) {
            if (char.uuid.toString().toLowerCase().contains(chrDataUUIDFragment)) {
              await char.setNotifyValue(true);
              _charSub?.cancel();
              _charSub = char.lastValueStream.listen((value) {
                if (value.isNotEmpty) {
                  _parseDataPacket(value);
                }
              });
            }
          }
        }
      }
    } catch (e) {
      debugPrint("Discover services error: \$e");
    }
  }

  void _parseDataPacket(List<int> data) {
    // Expected size: 42 bytes (1 char, 1 page, 20 * 2 bytes)
    if (data.length < 42) return;

    int channel = data[0];
    // int page = data[1]; 
    
    // We'll store the values in channelData map
    if (!channelData.containsKey(channel)) {
      channelData[channel] = [];
    }

    List<double> chList = channelData[channel]!;
    
    for (int i = 0; i < 20; i++) {
        int idx = 2 + (i * 2);
        int v = data[idx] | (data[idx + 1] << 8);
        
        // R calculation
        double r = 0.0;
        if (v < 4095) {
            r = 10000.0 * v / (4095.0 - v);
        } else {
            r = -1.0;
        }
        chList.add(r);
    }
    
    // Keep max 200 points per channel (to avoid OOM, scrolling window effect)
    if (chList.length > 200) {
        chList.removeRange(0, chList.length - 200);
    }
    
    _dataStreamController.add(channelData);
  }

  Future<bool> sendConfig(String ssid, String pw, String mqtt, List<int> mac) async {
    if (connectedDevice == null || !isConnected) return false;
    
    try {
      List<BluetoothService> services = await connectedDevice!.discoverServices();
      for (var service in services) {
        if (service.uuid.toString().toLowerCase().contains(svcConfigUUIDFragment)) {
          for (var char in service.characteristics) {
            if (char.uuid.toString().toLowerCase().contains(chrConfigUUIDFragment)) {
              String payload = jsonEncode({
                "ssid": ssid,
                "pw": pw,
                "mqtt": mqtt,
                "mac": mac
              });
              await char.write(utf8.encode(payload), withoutResponse: false);
              return true;
            }
          }
        }
      }
    } catch (e) {
      debugPrint("Send config error: \$e");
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
    super.dispose();
  }
}
