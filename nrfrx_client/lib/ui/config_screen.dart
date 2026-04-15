import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/ble_provider.dart';
import '../providers/mqtt_provider.dart';
import '../l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ConfigScreen extends StatefulWidget {
  const ConfigScreen({super.key});

  @override
  State<ConfigScreen> createState() => _ConfigScreenState();
}

class _ConfigScreenState extends State<ConfigScreen> {
  final _ssidController  = TextEditingController();
  final _pwController    = TextEditingController();
  final _mqttController  = TextEditingController();
  final _macController   = TextEditingController();

  bool _isSaving    = false;
  bool _mqttEnabled = true;

  @override
  void initState() {
    super.initState();
    _loadLocalDraft();
  }

  Future<void> _loadLocalDraft() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _ssidController.text  = prefs.getString('wifi_ssid') ?? 'myssid';
      _pwController.text    = prefs.getString('wifi_pw')   ?? 'mypassword';
      _mqttController.text  = prefs.getString('mqtt_uri')  ?? 'mqtt://192.168.1.100:1883';
      _macController.text   = prefs.getString('nrf_mac')   ?? '231,231,231,231,231';
      _mqttEnabled          = prefs.getBool('mqtt_enabled') ?? true;
    });
  }

  Future<void> _saveLocalDraft() async {
    final prefs = await SharedPreferences.getInstance();
    prefs.setString('wifi_ssid',    _ssidController.text);
    prefs.setString('wifi_pw',      _pwController.text);
    prefs.setString('mqtt_uri',     _mqttController.text);
    prefs.setString('nrf_mac',      _macController.text);
    prefs.setBool  ('mqtt_enabled', _mqttEnabled);
  }

  Future<void> _sendToDevice() async {
    setState(() => _isSaving = true);

    // Capture context-dependent objects before async gaps
    final ble       = Provider.of<BleProvider>(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final l10n      = AppLocalizations.of(context);

    await _saveLocalDraft();

    if (!ble.isConnected) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.bleNotConnected)));
      setState(() => _isSaving = false);
      return;
    }

    try {
      final macHex = _macController.text
          .split(',')
          .map((s) => int.parse(s.trim()))
          .toList();
      if (macHex.length != 5) {
        throw Exception(l10n.macFormatError);
      }

      final success = await ble.sendConfig(
        _ssidController.text,
        _pwController.text,
        _mqttController.text,
        macHex,
        mqttEnabled: _mqttEnabled,
      );

      messenger.showSnackBar(SnackBar(
        content: Text(success ? l10n.configSentSuccess : l10n.configSentFailed),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.errorMessage(e.toString()))));
    }

    setState(() => _isSaving = false);
  }

  @override
  Widget build(BuildContext context) {
    final mqtt = Provider.of<MqttProvider>(context);
    final l10n = AppLocalizations.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Built-in MQTT Broker ─────────────────────────────────────────
          Text(l10n.builtInBroker,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        mqtt.isRunning ? Icons.cloud_done : Icons.cloud_off,
                        color: mqtt.isRunning ? Colors.green : Colors.grey,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        mqtt.isRunning
                            ? l10n.brokerRunningStatus
                            : l10n.brokerStoppedStatus,
                        style: TextStyle(
                          color: mqtt.isRunning ? Colors.green : Colors.grey,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      ElevatedButton(
                        onPressed: mqtt.isRunning
                            ? () => mqtt.stopBroker()
                            : () => mqtt.startBroker(),
                        child: Text(
                            mqtt.isRunning ? l10n.stopBroker : l10n.startBroker),
                      ),
                    ],
                  ),
                  if (mqtt.isRunning) ...[
                    const SizedBox(height: 8),
                    Text(l10n.mqttAddressForEsp32,
                        style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            'mqtt://${mqtt.brokerAddress}',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.copy, size: 18),
                          tooltip: l10n.copyTooltip,
                          onPressed: () {
                            Clipboard.setData(ClipboardData(
                                text: 'mqtt://${mqtt.brokerAddress}'));
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text(l10n.addressCopied),
                              duration: const Duration(seconds: 1),
                            ));
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(l10n.tapToUseMqttUri,
                        style: const TextStyle(fontSize: 11, color: Colors.grey)),
                    TextButton(
                      onPressed: () => setState(() {
                        _mqttController.text = 'mqtt://${mqtt.brokerAddress}';
                      }),
                      child: Text(l10n.useAsMqttUri),
                    ),
                  ],
                ],
              ),
            ),
          ),

          const SizedBox(height: 20),

          // ── ESP32 Config ─────────────────────────────────────────────────
          Text(l10n.esp32Config,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),

          TextField(
            controller: _ssidController,
            decoration: InputDecoration(
                labelText: l10n.wifiSsid, border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pwController,
            obscureText: true,
            decoration: InputDecoration(
                labelText: l10n.wifiPassword,
                border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _mqttController,
            decoration: InputDecoration(
                labelText: l10n.mqttUri, border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            title: Text(l10n.enableMqttPublishing),
            subtitle: Text(l10n.mqttPublishingSubtitle),
            value: _mqttEnabled,
            onChanged: (v) => setState(() => _mqttEnabled = v),
            contentPadding: EdgeInsets.zero,
          ),

          const SizedBox(height: 16),
          Text(l10n.nrfRxAddress,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text(l10n.nrfRxAddressFormat),
          const SizedBox(height: 8),
          TextField(
            controller: _macController,
            decoration: InputDecoration(
                labelText: l10n.macAddressLabel,
                border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _isSaving ? null : _sendToDevice,
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Text(l10n.pushConfigToEsp32,
                    style: const TextStyle(fontSize: 18)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
