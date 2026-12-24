import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../common/format.dart';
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
            platform: ref.watch(devicePlatformProvider),
            onCancel: () =>
                ref.read(transfersProvider.notifier).cancel(transfer.id),
          ),
    ],
  );
}

class _TransferCard extends StatelessWidget {
  const _TransferCard(
    this.transfer, {
    required this.platform,
    required this.onCancel,
  });

  final Transfer transfer;
  final DevicePlatform platform;
  final VoidCallback onCancel;

  String get _status {
    final name = transfer.deviceName;
    return switch (transfer.state) {
      TransferState.waiting => 'Waiting for $name to accept',
      TransferState.moving => _progress,
      TransferState.done when transfer.isIncoming =>
        'Saved ${platform.savedPlace}',
      TransferState.done => 'Sent to $name',
      TransferState.stopped => switch (transfer.failure) {
        final failure? => explainFailure(failure),
        null => 'Stopped',
      },
    };
  }

  String get _progress {
    final moved = transfer.movedBytes;
    final total = transfer.totalBytes;
    final parts = ['${formatSize(moved)} of ${formatSize(total)}'];
    final milliseconds = transfer.elapsed.inMilliseconds;
    // Early estimates jump around too much to be useful.
    if (moved > 0 && milliseconds > 1000) {
      final speed = moved * 1000 / milliseconds;
      parts
        ..add('${formatSize(speed.round())} per second')
        ..add(
          formatTimeLeft(Duration(seconds: ((total - moved) / speed).round())),
        );
    }
    return parts.join(', ');
  }

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: Icon(switch (transfer.state) {
        TransferState.waiting => Icons.hourglass_empty,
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
          if (transfer.isRunning && platform.mustStayOnScreen)
            const Text('Keep FerryDrop on the screen until this ends.'),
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
