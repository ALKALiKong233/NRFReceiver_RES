import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import '../services/mqtt_broker.dart';

/// Provides MQTT data to the UI.
///
/// Starts an embedded MQTT v3.1.1 broker so ESP32 devices can publish to
/// `nrfrx/data` without an external broker.
///
/// Each ESP32 device publishes with its own `uuid` field:
///   {"uuid":"...","ts":T,"sender":N,...,"content":[{"channel":N,"res":[...]}]}
///
/// The provider tracks channel data per UUID and lets the UI switch between
/// devices via [selectDevice].
class MqttProvider with ChangeNotifier {
  static const int brokerPort = 1883;

  final MqttBroker _broker = MqttBroker();

  // ── Per-device state ─────────────────────────────────────────────────────

  /// uuid → (channel → list of R values)
  final Map<String, Map<int, List<double>>> _deviceData = {};

  /// UUIDs seen so far, in order of first appearance.
  List<String> knownUuids = [];

  /// Currently selected device UUID (null until first message arrives).
  String? selectedUuid;

  /// Channel data for the currently selected device.
  Map<int, List<double>> get channelData =>
      selectedUuid != null ? (_deviceData[selectedUuid] ?? {}) : {};

  // ── Broker / IP ──────────────────────────────────────────────────────────

  String? _localIp;
  String? get localIp => _localIp;
  bool get isRunning => _broker.isRunning;
  String get brokerAddress =>
      _localIp != null ? '$_localIp:$brokerPort' : '...';

  // ── Log ─────────────────────────────────────────────────────────────────

  /// Global log of all received JSON payloads (newest last, max 200 entries).
  final List<String> logs = [];

  // ── Streams ──────────────────────────────────────────────────────────────

  final StreamController<Map<int, List<double>>> _dataStreamController =
      StreamController<Map<int, List<double>>>.broadcast();
  Stream<Map<int, List<double>>> get dataStream =>
      _dataStreamController.stream;

  final StreamController<List<String>> _logStreamController =
      StreamController<List<String>>.broadcast();
  Stream<List<String>> get logStream => _logStreamController.stream;

  // ── Lifecycle ────────────────────────────────────────────────────────────

  MqttProvider() {
    _broker.addPublishListener(_onPublish);
  }

  Future<void> startBroker() async {
    if (_broker.isRunning) return;
    try {
      await _broker.start(port: brokerPort);
      _localIp = await getLocalIpAddress();
      notifyListeners();
    } catch (e) {
      debugPrint('MqttProvider: failed to start broker: $e');
    }
  }

  Future<void> stopBroker() async {
    await _broker.stop();
    notifyListeners();
  }

  void clearLogs() {
    logs.clear();
    _logStreamController.add([]);
  }

  /// Switch the active device. Immediately pushes the device's existing data
  /// to [dataStream] so the chart updates without waiting for new packets.
  void selectDevice(String uuid) {
    if (!knownUuids.contains(uuid) || selectedUuid == uuid) return;
    selectedUuid = uuid;
    _dataStreamController.add(channelData);
    notifyListeners();
  }

  @override
  void dispose() {
    _broker.removePublishListener(_onPublish);
    _broker.stop();
    _dataStreamController.close();
    _logStreamController.close();
    super.dispose();
  }

  // ── Internal ─────────────────────────────────────────────────────────────

  void _onPublish(String topic, Uint8List payload) {
    if (topic != 'nrfrx/data') return;
    final String jsonStr;
    try {
      jsonStr = utf8.decode(payload);
    } catch (_) {
      return;
    }
    _parseMqttMessage(jsonStr);
  }

  void _parseMqttMessage(String jsonStr) {
    try {
      final map = jsonDecode(jsonStr) as Map<String, dynamic>;
      final String uuid =
          (map['uuid'] as String?)?.trim().isNotEmpty == true
              ? map['uuid'] as String
              : 'unknown';

      final contentRaw = map['content'];
      if (contentRaw is! List) return;

      // Register new device
      final bool isNew = !_deviceData.containsKey(uuid);
      if (isNew) {
        _deviceData[uuid] = {};
        knownUuids = List.unmodifiable([...knownUuids, uuid]);
        selectedUuid ??= uuid; // auto-select first device
        // Notify UI so the UUID chip strip appears
        notifyListeners();
      }

      final deviceCh = _deviceData[uuid]!;
      for (final item in contentRaw) {
        if (item is! Map<String, dynamic>) continue;
        final int channel = (item['channel'] as num).toInt();
        final resList = item['res'];
        if (resList is! List) continue;
        final List<double> res =
            resList.map((v) => (v as num).toDouble()).toList();
        deviceCh.putIfAbsent(channel, () => []).addAll(res);
        final chList = deviceCh[channel]!;
        if (chList.length > 200) {
          chList.removeRange(0, chList.length - 200);
        }
      }

      logs.add(jsonStr);
      if (logs.length > 200) logs.removeAt(0);
      _logStreamController.add(List.unmodifiable(logs));

      // Only push data stream for the selected device
      if (uuid == selectedUuid) {
        _dataStreamController.add(channelData);
      }
    } catch (e) {
      debugPrint('MqttProvider: JSON parse error: $e');
    }
  }
}
