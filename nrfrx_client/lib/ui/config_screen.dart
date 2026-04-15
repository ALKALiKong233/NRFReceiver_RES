import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/ble_provider.dart';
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
    });
  }

  Future<void> _saveLocalDraft() async {
    final prefs = await SharedPreferences.getInstance();
    prefs.setString('wifi_ssid', _ssidController.text);
    prefs.setString('wifi_pw', _pwController.text);
    prefs.setString('mqtt_uri', _mqttController.text);
    prefs.setString('nrf_mac', _macController.text);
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
      List<int> macHex = _macController.text
          .split(',')
          .map((s) => int.parse(s.trim()))
          .toList();
      if (macHex.length != 5) {
        throw Exception('MAC must contain exactly 5 comma-separated bytes');
      }

      bool success = await ble.sendConfig(
        _ssidController.text,
        _pwController.text,
        _mqttController.text,
        macHex,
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
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Network & MQTT Configuration',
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
          const SizedBox(height: 24),
          const Text('NRF24L01 RX Address',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text(
              'Format as 5 comma-separated integers (0-255). Default is 231,231,231,231,231 (0xE7)'),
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
