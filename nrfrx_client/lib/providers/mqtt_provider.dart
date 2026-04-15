import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import '../services/mqtt_broker.dart';

/// Provides MQTT data to the UI.
///
/// Starts an embedded MQTT v3.1.1 broker on [brokerPort] so that an ESP32
/// publishing to `nrfrx/data` on the phone's IP address can send data without
/// requiring an external broker.
///
/// The ESP32 publishes full-round JSON:
///   {"ts":T,"sender":N,"channel_sum":N,"page":N,"freq":N,
///    "content":[{"channel":N,"page":N,"res":[f0..f19]}, ...]}
///
/// Each entry in `content` is unpacked into [channelData] and logged.
class MqttProvider with ChangeNotifier {
  static const int brokerPort = 1883;

  final MqttBroker _broker = MqttBroker();

  /// Real-time channel data: channel ID -> list of R values (newest last, max 200)
  Map<int, List<double>> channelData = {};

  /// Received log entries (newest last, max 200)
  final List<String> logs = [];

  String? _localIp;
  String? get localIp => _localIp;
  bool get isRunning => _broker.isRunning;

  String get brokerAddress =>
      _localIp != null ? '$_localIp:$brokerPort' : '(detecting IP...)';

  final StreamController<Map<int, List<double>>> _dataStreamController =
      StreamController<Map<int, List<double>>>.broadcast();
  Stream<Map<int, List<double>>> get dataStream =>
      _dataStreamController.stream;

  final StreamController<List<String>> _logStreamController =
      StreamController<List<String>>.broadcast();
  Stream<List<String>> get logStream => _logStreamController.stream;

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
      debugPrint("MqttProvider: failed to start broker: $e");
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
      final contentRaw = map['content'];
      if (contentRaw is! List) return;

      for (final item in contentRaw) {
        if (item is! Map<String, dynamic>) continue;
        final int channel = (item['channel'] as num).toInt();
        final resList = item['res'];
        if (resList is! List) continue;
        final List<double> res =
            resList.map((v) => (v as num).toDouble()).toList();

        channelData.putIfAbsent(channel, () => []).addAll(res);
        final chList = channelData[channel]!;
        if (chList.length > 200) {
          chList.removeRange(0, chList.length - 200);
        }
      }

      logs.add(jsonStr);
      if (logs.length > 200) logs.removeAt(0);

      _logStreamController.add(List.unmodifiable(logs));
      _dataStreamController.add(channelData);
    } catch (e) {
      debugPrint("MqttProvider: JSON parse error: $e");
    }
  }

  @override
  void dispose() {
    _broker.removePublishListener(_onPublish);
    _broker.stop();
    _dataStreamController.close();
    _logStreamController.close();
    super.dispose();
  }
}
