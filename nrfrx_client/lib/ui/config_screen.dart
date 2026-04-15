import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/ble_provider.dart';
import '../providers/mqtt_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ConfigScreen extends StatefulWidget {
  const ConfigScreen({super.key});

  @override
  State<ConfigScreen> createState() => _ConfigScreenState();
}

class _ConfigScreenState extends State<ConfigScreen> {
  final _ssidController = TextEditingController();
  final _pwController = TextEditingController();
  final _mqttController = TextEditingController();
  final _macController = TextEditingController();

  bool _isSaving = false;
  bool _mqttEnabled = true;

  @override
  void initState() {
    super.initState();
    _loadLocalDraft();
  }

  Future<void> _loadLocalDraft() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _ssidController.text = prefs.getString('wifi_ssid') ?? 'myssid';
      _pwController.text = prefs.getString('wifi_pw') ?? 'mypassword';
      _mqttController.text =
          prefs.getString('mqtt_uri') ?? 'mqtt://192.168.1.100:1883';
      _macController.text =
          prefs.getString('nrf_mac') ?? '231,231,231,231,231';
      _mqttEnabled = prefs.getBool('mqtt_enabled') ?? true;
    });
  }

  Future<void> _saveLocalDraft() async {
    final prefs = await SharedPreferences.getInstance();
    prefs.setString('wifi_ssid', _ssidController.text);
    prefs.setString('wifi_pw', _pwController.text);
    prefs.setString('mqtt_uri', _mqttController.text);
    prefs.setString('nrf_mac', _macController.text);
    prefs.setBool('mqtt_enabled', _mqttEnabled);
  }

  Future<void> _sendToDevice() async {
    setState(() {
      _isSaving = true;
    });

    // Capture context-dependent objects before async gaps
    final ble = Provider.of<BleProvider>(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);

    await _saveLocalDraft();

    if (!ble.isConnected) {
      messenger.showSnackBar(
          const SnackBar(content: Text('BLE not connected!')));
      setState(() {
        _isSaving = false;
      });
      return;
    }

    try {
      final macHex = _macController.text
          .split(',')
          .map((s) => int.parse(s.trim()))
          .toList();
      if (macHex.length != 5) {
        throw Exception('MAC must contain exactly 5 comma-separated bytes');
      }

      final success = await ble.sendConfig(
        _ssidController.text,
        _pwController.text,
        _mqttController.text,
        macHex,
        mqttEnabled: _mqttEnabled,
      );

      if (success) {
        messenger.showSnackBar(const SnackBar(
            content:
                Text('Config sent successfully! The ESP32 will reboot.')));
      } else {
        messenger.showSnackBar(
            const SnackBar(content: Text('Failed to send config.')));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Error: $e')));
    }

    setState(() {
      _isSaving = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final mqtt = Provider.of<MqttProvider>(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Built-in MQTT Broker ───────────────────────────────────────
          const Text('Built-in MQTT Broker',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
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
                        mqtt.isRunning
                            ? Icons.cloud_done
                            : Icons.cloud_off,
                        color: mqtt.isRunning ? Colors.green : Colors.grey,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        mqtt.isRunning ? 'Running' : 'Stopped',
                        style: TextStyle(
                            color: mqtt.isRunning ? Colors.green : Colors.grey,
                            fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      ElevatedButton(
                        onPressed: mqtt.isRunning
                            ? () => mqtt.stopBroker()
                            : () => mqtt.startBroker(),
                        child: Text(mqtt.isRunning ? 'Stop' : 'Start'),
                      ),
                    ],
                  ),
                  if (mqtt.isRunning) ...[
                    const SizedBox(height: 8),
                    const Text('MQTT address for ESP32:',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            'mqtt://${mqtt.brokerAddress}',
                            style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 14,
                                fontWeight: FontWeight.bold),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.copy, size: 18),
                          tooltip: 'Copy',
                          onPressed: () {
                            Clipboard.setData(ClipboardData(
                                text:
                                    'mqtt://${mqtt.brokerAddress}'));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('Address copied to clipboard'),
                                  duration: Duration(seconds: 1)),
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                        'Tap the address to use it as MQTT URI below',
                        style: TextStyle(fontSize: 11, color: Colors.grey)),
                    TextButton(
                      onPressed: () => setState(() {
                        _mqttController.text =
                            'mqtt://${mqtt.brokerAddress}';
                      }),
                      child: const Text('Use as MQTT URI'),
                    ),
                  ],
                ],
              ),
            ),
          ),

          const SizedBox(height: 20),

          // ── ESP32 Config ───────────────────────────────────────────────
          const Text('ESP32 Network & MQTT Configuration',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          TextField(
            controller: _ssidController,
            decoration: const InputDecoration(
                labelText: 'Wi-Fi SSID', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pwController,
            decoration: const InputDecoration(
                labelText: 'Wi-Fi Password', border: OutlineInputBorder()),
            obscureText: true,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _mqttController,
            decoration: const InputDecoration(
                labelText: 'MQTT URI', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            title: const Text('Enable MQTT publishing'),
            subtitle: const Text(
                'When off, ESP32 only streams via BLE and saves power'),
            value: _mqttEnabled,
            onChanged: (v) => setState(() => _mqttEnabled = v),
            contentPadding: EdgeInsets.zero,
          ),

          const SizedBox(height: 16),
          const Text('NRF24L01 RX Address',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text(
              'Format: 5 comma-separated integers (0-255). Default: 231,231,231,231,231'),
          const SizedBox(height: 8),
          TextField(
            controller: _macController,
            decoration: const InputDecoration(
                labelText: 'MAC Address (e.g. 231,231,231,231,231)',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _isSaving ? null : _sendToDevice,
              child: const Padding(
                padding: EdgeInsets.all(16.0),
                child: Text('Push Config to ESP32',
                    style: TextStyle(fontSize: 18)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
