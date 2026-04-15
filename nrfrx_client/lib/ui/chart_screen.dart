import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:provider/provider.dart';
import '../providers/ble_provider.dart';
import '../providers/mqtt_provider.dart';
import '../l10n/app_localizations.dart';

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
    final ble  = Provider.of<BleProvider>(context);
    final mqtt = Provider.of<MqttProvider>(context);
    final l10n = AppLocalizations.of(context);

    return Column(
      children: [
        // ── Data-source selector ─────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: SegmentedButton<DataSource>(
            segments: [
              ButtonSegment(
                value: DataSource.ble,
                label: Text(l10n.bleSource),
                icon: Icon(
                  ble.isConnected
                      ? Icons.bluetooth_connected
                      : Icons.bluetooth_disabled,
                  size: 16,
                ),
              ),
              ButtonSegment(
                value: DataSource.mqtt,
                label: Text(l10n.mqttSource),
                icon: Icon(
                  mqtt.isRunning ? Icons.cloud_done : Icons.cloud_off,
                  size: 16,
                ),
              ),
            ],
            selected: {_source},
            onSelectionChanged: (s) => setState(() => _source = s.first),
          ),
        ),

        // ── UUID device selector (MQTT only) ─────────────────────────────
        if (_source == DataSource.mqtt && mqtt.knownUuids.isNotEmpty)
          _UuidSelector(mqtt: mqtt, l10n: l10n),

        // ── Chart ────────────────────────────────────────────────────────
        Expanded(
          child: _source == DataSource.ble
              ? _BleChart(ble: ble, colors: _channelColors, l10n: l10n)
              : _MqttChart(mqtt: mqtt, colors: _channelColors, l10n: l10n),
        ),
      ],
    );
  }
}

// ── UUID chip strip ───────────────────────────────────────────────────────────

class _UuidSelector extends StatelessWidget {
  const _UuidSelector({required this.mqtt, required this.l10n});
  final MqttProvider mqtt;
  final AppLocalizations l10n;

  /// Show only the first segment of the UUID (8 hex chars before the first '-').
  static String _shortId(String uuid) =>
      uuid.contains('-') ? uuid.substring(0, uuid.indexOf('-')) : uuid;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: mqtt.knownUuids.length,
        separatorBuilder: (context, index) => const SizedBox(width: 6),
        itemBuilder: (_, i) {
          final uuid = mqtt.knownUuids[i];
          final selected = mqtt.selectedUuid == uuid;
          return ChoiceChip(
            label: Text(
              _shortId(uuid),
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: selected ? Colors.white : null,
              ),
            ),
            selected: selected,
            selectedColor: Theme.of(context).colorScheme.primary,
            tooltip: uuid,
            onSelected: (_) => mqtt.selectDevice(uuid),
          );
        },
      ),
    );
  }
}

// ── BLE chart ─────────────────────────────────────────────────────────────────

class _BleChart extends StatelessWidget {
  const _BleChart(
      {required this.ble, required this.colors, required this.l10n});
  final BleProvider ble;
  final List<Color> colors;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    if (!ble.isConnected) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.bluetooth_disabled, size: 64, color: Colors.grey),
            const SizedBox(height: 16),
            Text(l10n.notConnected,
                style: const TextStyle(fontSize: 18, color: Colors.grey)),
            if (ble.isScanning) ...[
              const SizedBox(height: 8),
              const CircularProgressIndicator(),
              const SizedBox(height: 8),
              Text(l10n.scanning),
            ],
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => ble.startScan(),
              child: Text(l10n.scanAndConnect),
            ),
          ],
        ),
      );
    }

    return StreamBuilder<Map<int, List<double>>>(
      stream: ble.dataStream,
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.data!.isEmpty) {
          return Center(child: Text(l10n.waitingForData));
        }
        return _LineChart(data: snapshot.data!, colors: colors);
      },
    );
  }
}

// ── MQTT chart ────────────────────────────────────────────────────────────────

class _MqttChart extends StatelessWidget {
  const _MqttChart(
      {required this.mqtt, required this.colors, required this.l10n});
  final MqttProvider mqtt;
  final List<Color> colors;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    if (!mqtt.isRunning) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.cloud_off, size: 64, color: Colors.grey),
            const SizedBox(height: 16),
            Text(l10n.brokerNotRunning,
                style: const TextStyle(fontSize: 18, color: Colors.grey)),
            const SizedBox(height: 8),
            Text(l10n.startInConfig,
                style: const TextStyle(color: Colors.grey)),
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
              Text(l10n.brokerRunningWaiting),
              const SizedBox(height: 8),
              Text(
                l10n.brokerAddressLabel('mqtt://${mqtt.brokerAddress}'),
                style:
                    const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ],
          );
        }
        return _LineChart(data: snapshot.data!, colors: colors);
      },
    );
  }
}

// ── Shared line chart ─────────────────────────────────────────────────────────

class _LineChart extends StatelessWidget {
  const _LineChart({required this.data, required this.colors});
  final Map<int, List<double>> data;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    final List<LineChartBarData> lineBarsData = [];
    double maxY = 1.0;

    for (final ch in data.keys) {
      final List<FlSpot> spots = [];
      for (int i = 0; i < data[ch]!.length; i++) {
        final double v = data[ch]![i];
        if (v > maxY) maxY = v;
        if (v >= 0 && v < 50000) spots.add(FlSpot(i.toDouble(), v));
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
                    sideTitles: SideTitles(showTitles: true, reservedSize: 40),
                  ),
                  rightTitles: AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(showTitles: true, reservedSize: 30),
                  ),
                  topTitles: AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                ),
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: true),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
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
