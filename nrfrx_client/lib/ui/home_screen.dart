import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:provider/provider.dart';
import '../providers/ble_provider.dart';
import '../l10n/app_localizations.dart';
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
    final l10n = AppLocalizations.of(context);
    if (ble.foundDevices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.noDevicesFound)),
      );
    } else {
      _showDevicePicker(ble);
    }
  }

  void _showDevicePicker(BleProvider ble) {
    final l10n = AppLocalizations.of(context);
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(l10n.selectDevice,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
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

  String _deviceName(BluetoothDevice device) =>
      device.platformName.isNotEmpty ? device.platformName : device.advName;

  @override
  Widget build(BuildContext context) {
    final ble = Provider.of<BleProvider>(context);
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.appTitle),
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
        onTap: (i) => setState(() => _currentIndex = i),
        items: [
          BottomNavigationBarItem(
            icon: const Icon(Icons.show_chart),
            label: l10n.navWaveforms,
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.list_alt),
            label: l10n.navLog,
          ),
          BottomNavigationBarItem(
            icon: const Icon(Icons.settings),
            label: l10n.navConfig,
          ),
        ],
      ),
    );
  }
}
