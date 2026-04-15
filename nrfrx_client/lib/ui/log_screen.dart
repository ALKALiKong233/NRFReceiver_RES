import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/ble_provider.dart';

class LogScreen extends StatelessWidget {
  const LogScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ble = Provider.of<BleProvider>(context, listen: false);

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton.icon(
              onPressed: () => ble.clearLogs(),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Clear'),
            ),
          ],
        ),
        Expanded(
          child: StreamBuilder<List<String>>(
            stream: ble.logStream,
            builder: (ctx, snap) {
              final logs = snap.data ?? List.unmodifiable(ble.logs);
              if (logs.isEmpty) {
                return const Center(
                  child: Text('No data received yet',
                      style: TextStyle(color: Colors.grey)),
                );
              }
              return ListView.builder(
                reverse: true,
                itemCount: logs.length,
                itemBuilder: (_, i) {
                  final entry = logs[logs.length - 1 - i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    child: SelectableText(
                      entry,
                      style: const TextStyle(
                          fontFamily: 'monospace', fontSize: 11),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
