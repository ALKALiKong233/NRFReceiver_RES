import 'package:flutter/material.dart';

/// Minimal hand-written localization — no code generation required.
///
/// Add a new language by inserting its language code in [supportedLocales]
/// and adding a branch in [_s].
class AppLocalizations {
  const AppLocalizations(this._locale);
  final Locale _locale;

  // ── Lookup ────────────────────────────────────────────────────────────────

  static AppLocalizations of(BuildContext context) =>
      Localizations.of<AppLocalizations>(context, AppLocalizations)!;

  static const LocalizationsDelegate<AppLocalizations> delegate = _Delegate();

  static const supportedLocales = [Locale('en'), Locale('zh')];

  // ── Strings ───────────────────────────────────────────────────────────────

  String get appTitle => _s('NRF Rx Monitor', 'NRF 接收监控');

  // Navigation
  String get navWaveforms => _s('Waveforms', '波形');
  String get navLog       => _s('Log', '日志');
  String get navConfig    => _s('Config', '配置');

  // Home / BLE scan
  String get selectDevice  => _s('Select Device', '选择设备');
  String get noDevicesFound => _s('No ESP-NRF devices found', '未找到 ESP-NRF 设备');

  // Chart source selector
  String get bleSource  => _s('BLE', '蓝牙');
  String get mqttSource => _s('MQTT', 'MQTT');

  // BLE chart states
  String get notConnected  => _s('Not connected to NRF Bridge', '未连接到 NRF Bridge');
  String get scanning      => _s('Scanning...', '扫描中…');
  String get scanAndConnect => _s('Scan & Connect', '扫描并连接');
  String get waitingForData => _s('Waiting for channel data...', '等待通道数据…');

  // MQTT chart states
  String get brokerNotRunning   => _s('Built-in MQTT broker is not running', '内置 MQTT 服务器未运行');
  String get startInConfig      => _s('Start it in the Config tab', '请在「配置」页启动');
  String get brokerRunningWaiting =>
      _s('Broker running — waiting for ESP32 data...', '服务器运行中，等待 ESP32 数据…');
  String brokerAddressLabel(String addr) =>
      _s('Address: $addr', '地址：$addr');

  // UUID device selector
  String get deviceLabel  => _s('Device', '设备');
  String get noUuidData   => _s('No device data received yet', '尚未收到设备数据');

  // Log screen
  String get clearLog  => _s('Clear', '清空');
  String get noDataYet => _s('No data received yet', '尚未接收到数据');

  // Config — broker card
  String get builtInBroker      => _s('Built-in MQTT Broker', '内置 MQTT 服务器');
  String get brokerRunningStatus => _s('Running', '运行中');
  String get brokerStoppedStatus => _s('Stopped', '已停止');
  String get stopBroker         => _s('Stop', '停止');
  String get startBroker        => _s('Start', '启动');
  String get mqttAddressForEsp32 =>
      _s('MQTT address for ESP32:', 'ESP32 使用的 MQTT 地址：');
  String get tapToUseMqttUri =>
      _s('Tap the address to fill it as MQTT URI', '点击下方按钮将地址填入 MQTT URI');
  String get useAsMqttUri    => _s('Use as MQTT URI', '用作 MQTT URI');
  String get addressCopied   => _s('Address copied to clipboard', '地址已复制到剪贴板');
  String get copyTooltip     => _s('Copy', '复制');

  // Config — ESP32 settings
  String get esp32Config         => _s('ESP32 Network & MQTT Config', 'ESP32 网络与 MQTT 配置');
  String get wifiSsid            => _s('Wi-Fi SSID', 'Wi-Fi 名称');
  String get wifiPassword        => _s('Wi-Fi Password', 'Wi-Fi 密码');
  String get mqttUri             => _s('MQTT URI', 'MQTT URI');
  String get enableMqttPublishing => _s('Enable MQTT publishing', '启用 MQTT 推送');
  String get mqttPublishingSubtitle =>
      _s('When off, ESP32 only streams via BLE and saves power',
         '关闭后 ESP32 仅通过蓝牙传输数据，降低功耗');
  String get nrfRxAddress        => _s('NRF24L01 RX Address', 'NRF24L01 接收地址');
  String get nrfRxAddressFormat  =>
      _s('Format: 5 comma-separated integers (0–255). Default: 231,231,231,231,231',
         '格式：5 个逗号分隔的整数（0–255），默认：231,231,231,231,231');
  String get macAddressLabel =>
      _s('MAC Address (e.g. 231,231,231,231,231)',
         '接收地址（例：231,231,231,231,231）');
  String get pushConfigToEsp32 => _s('Push Config to ESP32', '推送配置到 ESP32');

  // Config — send result
  String get bleNotConnected  => _s('BLE not connected!', '蓝牙未连接！');
  String get configSentSuccess =>
      _s('Config sent! The ESP32 will reboot.', '配置已发送！ESP32 将重启。');
  String get configSentFailed => _s('Failed to send config.', '配置发送失败。');
  String get macFormatError =>
      _s('MAC must contain exactly 5 comma-separated bytes',
         '接收地址必须包含 5 个逗号分隔的整数');
  String errorMessage(String err) => _s('Error: $err', '错误：$err');

  // ── Internal ──────────────────────────────────────────────────────────────

  String _s(String en, String zh) =>
      _locale.languageCode == 'zh' ? zh : en;
}

class _Delegate extends LocalizationsDelegate<AppLocalizations> {
  const _Delegate();

  @override
  bool isSupported(Locale locale) => AppLocalizations.supportedLocales
      .any((l) => l.languageCode == locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      AppLocalizations(locale);

  @override
  bool shouldReload(_Delegate old) => false;
}
