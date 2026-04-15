import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:provider/provider.dart';
import '../providers/ble_provider.dart';
import 'chart_screen.dart';
import 'config_screen.dart';
import 'log_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _currentIndex = 0;

  static const _screens = [ChartScreen(), LogScreen(), ConfigScreen()];

  Future<void> _onBtPressed(BleProvider ble) async {
    if (ble.isConnected) {
      ble.disconnect();
      return;
    }
    await ble.startScan();
    if (!mounted) return;
    if (ble.foundDevices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No ESP-NRF devices found')),
      );
    } else {
      _showDevicePicker(ble);
    }
  }

  void _showDevicePicker(BleProvider ble) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Select Device',
                  style:
                      TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
            ListView.builder(
              shrinkWrap: true,
              itemCount: ble.foundDevices.length,
              itemBuilder: (_, i) {
                final r = ble.foundDevices[i];
                final name = _deviceName(r.device);
                return ListTile(
                  leading: const Icon(Icons.bluetooth),
                  title: Text(name),
                  subtitle: Text(r.device.remoteId.toString()),
                  onTap: () {
                    Navigator.pop(ctx);
                    ble.connectTo(r.device);
                  },
                );
              },
            ),
          ],
        );
      },
    );
  }

  String _deviceName(BluetoothDevice device) {
    return device.platformName.isNotEmpty
        ? device.platformName
        : device.advName;
  }

  @override
  Widget build(BuildContext context) {
    final ble = Provider.of<BleProvider>(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('NRF RX Monitor'),
        actions: [
          if (ble.isScanning)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white),
              ),
            )
          else
            IconButton(
              icon: Icon(ble.isConnected
                  ? Icons.bluetooth_connected
                  : Icons.bluetooth),
              onPressed: () => _onBtPressed(ble),
            ),
        ],
      ),
      body: _screens[_currentIndex],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: (index) => setState(() => _currentIndex = index),
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.show_chart),
            label: 'Waveforms',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.list_alt),
            label: 'Log',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.settings),
            label: 'Config',
          ),
        ],
      ),
    );
  }
}
