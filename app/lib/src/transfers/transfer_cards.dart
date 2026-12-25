import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../common/format.dart';
import '../history/received_files.dart';
import '../platform/device_platform.dart';
import 'failure_text.dart';
import 'transfers.dart';

/// Shows the transfers in one direction. Takes no space if there are none.
class TransferCards extends ConsumerWidget {
  const TransferCards({required this.isIncoming, super.key});

  final bool isIncoming;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final transfer in ref.watch(transfersProvider))
        if (transfer.isIncoming == isIncoming)
          _TransferCard(
            transfer,
            onCancel: () =>
                ref.read(transfersProvider.notifier).cancel(transfer.id),
            onSendAgain: () =>
                ref.read(transfersProvider.notifier).sendAgain(transfer.id),
            platform: ref.watch(devicePlatformProvider),
          ),
    ],
  );
}

class _TransferCard extends StatelessWidget {
  const _TransferCard(
    this.transfer, {
    required this.onCancel,
    required this.onSendAgain,
    required this.platform,
  });

  final Transfer transfer;
  final VoidCallback onCancel;
  final VoidCallback onSendAgain;
  final DevicePlatform platform;

  String get _status {
    final name = transfer.deviceName;
    return switch (transfer.state) {
      TransferState.waiting => 'Waiting for $name to accept',
      TransferState.moving when transfer.isInterrupted =>
        'Waiting for $name. Continues at ${formatSize(transfer.movedBytes)} of '
            '${formatSize(transfer.totalBytes)} once both devices are on the '
            'same Wi-Fi with FerryDrop open.',
      TransferState.moving when transfer.isChecking =>
        'Checking the ${formatSize(transfer.movedBytes)} that already arrived',
      TransferState.moving => _progress,
      TransferState.done when transfer.isIncoming =>
        'Saved in Downloads, under FerryDrop',
      TransferState.done => 'Sent to $name',
      TransferState.stopped => explainTransferFailure(
        transfer.failure,
        isIncoming: transfer.isIncoming,
        name: name,
      ),
    };
  }

  String get _progress {
    final moved = transfer.movedBytes;
    final total = transfer.totalBytes;
    final parts = ['${formatSize(moved)} of ${formatSize(total)}'];
    final milliseconds = transfer.elapsed.inMilliseconds;
    // Early estimates jump around too much to be useful.
    final fresh = moved - transfer.resumedBytes;
    if (fresh > 0 && milliseconds > 1000) {
      final speed = fresh * 1000 / milliseconds;
      parts
        ..add('${formatSize(speed.round())} per second')
        ..add(
          formatTimeLeft(Duration(seconds: ((total - moved) / speed).round())),
        );
    }
    return parts.join(', ');
  }

  void _open(BuildContext context) => openReceivedFiles(
    context,
    platform,
    transfer.paths,
    fileCount: transfer.fileCount,
  );

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      onTap: transfer.paths.isEmpty ? null : () => _open(context),
      leading: Icon(switch (transfer.state) {
        TransferState.waiting => Icons.hourglass_empty,
        TransferState.moving when transfer.isInterrupted => Icons.wifi_off,
        TransferState.moving =>
          transfer.isIncoming ? Icons.download : Icons.upload,
        TransferState.done => Icons.check_circle_outline,
        TransferState.stopped => Icons.error_outline,
      }),
      title: Text(transfer.title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_status),
          if (transfer.state == TransferState.moving) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: transfer.totalBytes == 0
                  ? null
                  : transfer.movedBytes / transfer.totalBytes,
              semanticsLabel:
                  '${transfer.isIncoming ? 'Receiving' : 'Sending'} '
                  '${transfer.title}',
            ),
          ],
          if (transfer.paths.isNotEmpty || transfer.canSendAgain)
            Wrap(
              spacing: 8,
              children: [
                if (transfer.canSendAgain)
                  TextButton.icon(
                    onPressed: onSendAgain,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Try again'),
                  ),
                if (transfer.paths.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => _open(context),
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Open'),
                  ),
                if (transfer.paths.isNotEmpty && platform.canShowInFolder)
                  TextButton.icon(
                    onPressed: () => showReceivedFile(
                      context,
                      platform,
                      transfer.paths.first,
                    ),
                    icon: const Icon(Icons.folder_open),
                    label: const Text('Show in folder'),
                  ),
              ],
            ),
        ],
      ),
      trailing: transfer.isRunning
          ? IconButton(
              onPressed: onCancel,
              tooltip: 'Cancel ${transfer.title}',
              icon: const Icon(Icons.close),
            )
          : null,
    ),
  );
}
