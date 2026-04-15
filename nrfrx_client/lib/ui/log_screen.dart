import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/ble_provider.dart';
import '../l10n/app_localizations.dart';

class LogScreen extends StatelessWidget {
  const LogScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ble = Provider.of<BleProvider>(context, listen: false);
    final l10n = AppLocalizations.of(context);

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton.icon(
              onPressed: () => ble.clearLogs(),
              icon: const Icon(Icons.delete_outline),
              label: Text(l10n.clearLog),
            ),
          ],
        ),
        Expanded(
          child: StreamBuilder<List<String>>(
            stream: ble.logStream,
            builder: (ctx, snap) {
              final logs = snap.data ?? List.unmodifiable(ble.logs);
              if (logs.isEmpty) {
                return Center(
                  child: Text(l10n.noDataYet,
                      style: const TextStyle(color: Colors.grey)),
                );
              }
              return ListView.builder(
                reverse: true,
                itemCount: logs.length,
                itemBuilder: (_, i) {
                  final entry = logs[logs.length - 1 - i];
                  return Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
