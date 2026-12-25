import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../common/empty_state.dart';
import '../common/format.dart';
import '../platform/device_platform.dart';
import '../transfers/failure_text.dart';
import 'history.dart';
import 'received_files.dart';

class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  Future<void> _clear(BuildContext context, WidgetRef ref) async {
    final notifier = ref.read(historyProvider.notifier);
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear the history?'),
        content: const Text('The files themselves stay where they are.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (isSure ?? false) await notifier.clear();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(historyProvider).value;
    if (entries == null) return const SizedBox.shrink();
    if (entries.isEmpty) {
      return const EmptyState(
        icon: Icons.history,
        title: 'Nothing here yet',
        message:
            'The files you send and receive are listed here, on this device '
            'only.',
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: entries.length + 1,
          itemBuilder: (context, index) => index < entries.length
              ? _EntryTile(entries[index])
              : Padding(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: TextButton.icon(
                      onPressed: () => _clear(context, ref),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Clear history'),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class _EntryTile extends ConsumerWidget {
  const _EntryTile(this.entry);

  final HistoryEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(devicePlatformProvider);
    final texts = MaterialLocalizations.of(context);
    final name = entry.deviceName;
    final date = texts.formatMediumDate(entry.time);
    final time = texts.formatTimeOfDay(
      TimeOfDay.fromDateTime(entry.time),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final status = switch (entry.state) {
      HistoryState.running => 'In progress',
      HistoryState.done => null,
      HistoryState.stopped =>
        'Not finished. '
            '${explainTransferFailure(entry.failure, isIncoming: entry.isIncoming, name: name)}',
    };
    final canOpen = entry.paths.isNotEmpty;
    void open() => openReceivedFiles(
      context,
      platform,
      entry.paths,
      fileCount: entry.fileCount,
    );
    return ListTile(
      leading: Icon(
        entry.state == HistoryState.stopped
            ? Icons.error_outline
            : entry.isIncoming
            ? Icons.download
            : Icons.upload,
      ),
      title: Text(entry.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          '${entry.isIncoming ? 'From' : 'To'} $name, '
              '${formatSize(entry.totalBytes)}',
          '$date, $time',
          ?status,
        ].join('\n'),
      ),
      onTap: canOpen ? open : null,
      trailing: PopupMenuButton<VoidCallback>(
        tooltip: 'More for ${entry.title}',
        onSelected: (action) => action(),
        itemBuilder: (_) => [
          if (canOpen) PopupMenuItem(value: open, child: const Text('Open')),
          if (canOpen && platform.canShowInFolder)
            PopupMenuItem(
              value: () =>
                  showReceivedFile(context, platform, entry.paths.first),
              child: const Text('Show in folder'),
            ),
          PopupMenuItem(
            value: () => ref.read(historyProvider.notifier).remove(entry),
            child: const Text('Remove from history'),
          ),
        ],
      ),
    );
  }
}
