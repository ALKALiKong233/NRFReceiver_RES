import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/ble_provider.dart';
import 'chart_screen.dart';
import 'config_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _currentIndex = 0;

  @override
  Widget build(BuildContext context) {
    final bleProvider = Provider.of<BleProvider>(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('NRF RX Monitor'),
        actions: [
          IconButton(
            icon: Icon(bleProvider.isConnected ? Icons.bluetooth_connected : Icons.bluetooth),
            onPressed: () {
              if (bleProvider.isConnected) {
                bleProvider.disconnect();
              } else {
                bleProvider.scanAndConnect();
              }
            },
          ),
        ],
      ),
      body: _currentIndex == 0 ? ChartScreen() : ConfigScreen(),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: (index) {
          setState(() {
            _currentIndex = index;
          });
        },
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.show_chart),
            label: 'Waveforms',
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
