import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:provider/provider.dart';
import '../providers/ble_provider.dart';

class ChartScreen extends StatelessWidget {
  const ChartScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final bleProvider = Provider.of<BleProvider>(context);

    // List of colors for different channels
    final List<Color> channelColors = [
      Colors.red,
      Colors.blue,
      Colors.green,
      Colors.orange,
      Colors.purple,
      Colors.pink
    ];

    if (!bleProvider.isConnected) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.bluetooth_disabled, size: 64, color: Colors.grey),
            const SizedBox(height: 16),
            const Text("Not connected to NRF Bridge", style: TextStyle(fontSize: 18, color: Colors.grey)),
            if (bleProvider.isScanning) const CircularProgressIndicator(),
            if (bleProvider.isScanning) const SizedBox(height: 8),
            if (bleProvider.isScanning) const Text("Scanning..."),
            ElevatedButton(
              onPressed: () => bleProvider.scanAndConnect(),
              child: const Text('Scan & Connect'),
            )
          ],
        ),
      );
    }

    return StreamBuilder<Map<int, List<double>>>(
      stream: bleProvider.dataStream,
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.data!.isEmpty) {
          return const Center(child: Text("Waiting for channel data..."));
        }

        final data = snapshot.data!;
        
        List<LineChartBarData> lineBarsData = [];
        double maxY = 1.0;
        double minY = 0.0;

        for (int ch in data.keys) {
          List<FlSpot> spots = [];
          for (int i = 0; i < data[ch]!.length; i++) {
            double v = data[ch]![i];
            if (v > maxY) maxY = v;
            // Ignore -1 markers or extremely huge outliers for simple display bounds
            if (v >= 0 && v < 50000) { 
              spots.add(FlSpot(i.toDouble(), v));
            }
          }
          if (spots.isNotEmpty) {
            lineBarsData.add(LineChartBarData(
              spots: spots,
              isCurved: false,
              color: channelColors[ch % channelColors.length],
              barWidth: 2,
              isStrokeCapRound: false,
              dotData: FlDotData(show: false),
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
                    minY: minY,
                    maxY: maxY + 1000, // Top margin
                    titlesData: FlTitlesData(
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(showTitles: true, reservedSize: 40),
                      ),
                      rightTitles: AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(showTitles: true, reservedSize: 30),
                      ),
                      topTitles: AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                    ),
                    gridData: FlGridData(show: false),
                    borderData: FlBorderData(show: true),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Legend
              Wrap(
                spacing: 12.0,
                children: data.keys.map((ch) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(width: 12, height: 12, color: channelColors[ch % channelColors.length]),
                      const SizedBox(width: 4),
                      Text("CH \$ch"),
                    ],
                  );
                }).toList(),
              )
            ],
          ),
        );
      }
    );
  }
}
