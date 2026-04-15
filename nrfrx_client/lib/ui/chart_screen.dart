import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:provider/provider.dart';
import '../providers/ble_provider.dart';
import '../providers/mqtt_provider.dart';

enum DataSource { ble, mqtt }

class ChartScreen extends StatefulWidget {
  const ChartScreen({super.key});

  @override
  State<ChartScreen> createState() => _ChartScreenState();
}

class _ChartScreenState extends State<ChartScreen> {
  DataSource _source = DataSource.ble;

  static const List<Color> _channelColors = [
    Colors.red,
    Colors.blue,
    Colors.green,
    Colors.orange,
    Colors.purple,
    Colors.pink,
  ];

  @override
  Widget build(BuildContext context) {
    final ble = Provider.of<BleProvider>(context);
    final mqtt = Provider.of<MqttProvider>(context);

    final bool bleActive = ble.isConnected;
    final bool mqttActive = mqtt.isRunning;

    return Column(
      children: [
        // ── Source selector ──────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: SegmentedButton<DataSource>(
            segments: [
              ButtonSegment(
                value: DataSource.ble,
                label: const Text('BLE'),
                icon: Icon(
                  bleActive
                      ? Icons.bluetooth_connected
                      : Icons.bluetooth_disabled,
                  size: 16,
                ),
              ),
              ButtonSegment(
                value: DataSource.mqtt,
                label: const Text('MQTT'),
                icon: Icon(
                  mqttActive ? Icons.cloud_done : Icons.cloud_off,
                  size: 16,
                ),
              ),
            ],
            selected: {_source},
            onSelectionChanged: (s) => setState(() => _source = s.first),
          ),
        ),

        // ── Chart area ───────────────────────────────────────────────────
        Expanded(
          child: _source == DataSource.ble
              ? _BleChart(ble: ble, colors: _channelColors)
              : _MqttChart(mqtt: mqtt, colors: _channelColors),
        ),
      ],
    );
  }
}

// ── BLE chart ─────────────────────────────────────────────────────────────────

class _BleChart extends StatelessWidget {
  const _BleChart({required this.ble, required this.colors});

  final BleProvider ble;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    if (!ble.isConnected) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.bluetooth_disabled,
                size: 64, color: Colors.grey),
            const SizedBox(height: 16),
            const Text('Not connected to NRF Bridge',
                style: TextStyle(fontSize: 18, color: Colors.grey)),
            if (ble.isScanning) ...[
              const SizedBox(height: 8),
              const CircularProgressIndicator(),
              const SizedBox(height: 8),
              const Text('Scanning...'),
            ],
            ElevatedButton(
              onPressed: () => ble.startScan(),
              child: const Text('Scan & Connect'),
            ),
          ],
        ),
      );
    }

    return StreamBuilder<Map<int, List<double>>>(
      stream: ble.dataStream,
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.data!.isEmpty) {
          return const Center(child: Text('Waiting for channel data...'));
        }
        return _LineChart(data: snapshot.data!, colors: colors);
      },
    );
  }
}

// ── MQTT chart ────────────────────────────────────────────────────────────────

class _MqttChart extends StatelessWidget {
  const _MqttChart({required this.mqtt, required this.colors});

  final MqttProvider mqtt;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    if (!mqtt.isRunning) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.cloud_off, size: 64, color: Colors.grey),
            const SizedBox(height: 16),
            const Text('Built-in MQTT broker is not running',
                style: TextStyle(fontSize: 18, color: Colors.grey)),
            const SizedBox(height: 8),
            const Text('Start it in the Config tab',
                style: TextStyle(color: Colors.grey)),
          ],
        ),
      );
    }

    return StreamBuilder<Map<int, List<double>>>(
      stream: mqtt.dataStream,
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.data!.isEmpty) {
          return Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.cloud_done, size: 48, color: Colors.green),
              const SizedBox(height: 12),
              const Text('Broker running — waiting for ESP32 data...'),
              const SizedBox(height: 8),
              Text('Address: mqtt://${mqtt.brokerAddress}',
                  style: const TextStyle(
                      fontFamily: 'monospace', fontSize: 12)),
            ],
          );
        }
        return _LineChart(data: snapshot.data!, colors: colors);
      },
    );
  }
}

// ── Shared line chart widget ──────────────────────────────────────────────────

class _LineChart extends StatelessWidget {
  const _LineChart({required this.data, required this.colors});

  final Map<int, List<double>> data;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    List<LineChartBarData> lineBarsData = [];
    double maxY = 1.0;

    for (final ch in data.keys) {
      final List<FlSpot> spots = [];
      for (int i = 0; i < data[ch]!.length; i++) {
        final double v = data[ch]![i];
        if (v > maxY) maxY = v;
        if (v >= 0 && v < 50000) {
          spots.add(FlSpot(i.toDouble(), v));
        }
      }
      if (spots.isNotEmpty) {
        lineBarsData.add(LineChartBarData(
          spots: spots,
          isCurved: false,
          color: colors[ch % colors.length],
          barWidth: 2,
          isStrokeCapRound: false,
          dotData: const FlDotData(show: false),
        ));
      }
    }

    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        children: [
          Expanded(
            child: LineChart(
              LineChartData(
                lineBarsData: lineBarsData,
                minY: 0,
                maxY: maxY + 1000,
                titlesData: FlTitlesData(
                  leftTitles: AxisTitles(
                    sideTitles:
                        SideTitles(showTitles: true, reservedSize: 40),
                  ),
                  rightTitles: AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles:
                        SideTitles(showTitles: true, reservedSize: 30),
                  ),
                  topTitles: AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                ),
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: true),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12.0,
            children: data.keys.map((ch) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                      width: 12,
                      height: 12,
                      color: colors[ch % colors.length]),
                  const SizedBox(width: 4),
                  Text('CH $ch'),
                ],
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
