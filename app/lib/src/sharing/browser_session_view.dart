import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../common/empty_state.dart';
import '../common/format.dart';
import 'browser_session.dart';
import 'qr_code.dart';

/// Shows a running session, or an invitation to start one.
class BrowserSessionView extends ConsumerWidget {
  const BrowserSessionView({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onStart,
    super.key,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final void Function(BrowserSessionNotifier session) onStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(browserSessionProvider.notifier);
    return switch (ref.watch(browserSessionProvider)) {
      SessionOff(:final problem) => EmptyState(
        icon: icon,
        title: title,
        message: message,
        problem: problem,
        action: FilledButton(
          onPressed: () => onStart(notifier),
          child: Text(actionLabel),
        ),
      ),
      SessionStarting() => const Center(
        child: CircularProgressIndicator(semanticsLabel: 'Starting'),
      ),
      final SessionOn session => _RunningSession(session, notifier),
    };
  }
}

class _RunningSession extends StatelessWidget {
  const _RunningSession(this.session, this.notifier);

  final SessionOn session;
  final BrowserSessionNotifier notifier;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (session.invite case final invite?)
            _InviteCard(invite)
          else
            _ConnectionCard(session.browserName, notifier),
          for (final transfer in session.incoming)
            _IncomingCard(transfer, notifier),
          _FilesCard(session.files, notifier),
          if (session.invite != null) ...[
            const _ConnectionHelp(),
            _SecurityDetails(session.fingerprint),
          ],
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: notifier.stop,
            icon: const Icon(Icons.stop_circle_outlined),
            label: const Text('Stop sharing'),
          ),
        ],
      ),
    ),
  );
}

class _InviteCard extends StatelessWidget {
  const _InviteCard(this.invite);

  final ({List<String> urls, String code, String link}) invite;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('On the other device', style: text.titleLarge),
            const SizedBox(height: 4),
            const Text('Use the same Wi-Fi. Then scan this with its camera:'),
            const SizedBox(height: 12),
            Center(
              child: SizedBox(
                width: 220,
                child: QrCodeView(
                  data: invite.link,
                  label: 'QR code for connecting a browser',
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Or type all of this in its browser, including https:// and the '
              'number at the end:',
            ),
            for (final (index, url) in invite.urls.indexed) ...[
              if (index == 1) const Text('If that does not open, try:'),
              SelectableText(url, style: text.titleMedium),
            ],
            const SizedBox(height: 12),
            const Text('and enter this code:'),
            SelectableText(
              invite.code,
              semanticsLabel: invite.code.split('').join(' '),
              style: text.headlineMedium?.copyWith(letterSpacing: 4),
            ),
            const SizedBox(height: 12),
            Text(
              'The browser will warn that the connection is not private. That '
              'is expected, because this device made its own certificate. '
              'Choose Advanced or Show Details, then continue.',
              style: text.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard(this.browserName, this.notifier);

  final String? browserName;
  final BrowserSessionNotifier notifier;

  @override
  Widget build(BuildContext context) {
    final name = browserName;
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: Icon(name == null ? Icons.timer_off_outlined : Icons.link),
            title: Text(
              name == null ? 'The code has ended' : 'Connected to $name',
            ),
            subtitle: Text(
              name == null
                  ? 'It ends after ten minutes or five wrong tries.'
                  : 'Files it sends are saved in Downloads, under FerryDrop.',
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: TextButton.icon(
              onPressed: notifier.createInvite,
              icon: const Icon(Icons.qr_code),
              label: Text(
                name == null ? 'New code' : 'Connect another browser',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilesCard extends StatelessWidget {
  const _FilesCard(this.files, this.notifier);

  final List<SharedFile> files;
  final BrowserSessionNotifier notifier;

  static String _status(SharedFile file) {
    final size = formatSize(file.size);
    if (file.sentBytes == 0) return size;
    if (file.sentBytes >= file.size) return '$size, sent';
    return '${formatSize(file.sentBytes)} of $size sent';
  }

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(
            files.isEmpty
                ? 'You are not sending any files yet'
                : 'The browser can download',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        for (final file in files)
          ListTile(
            title: Text(file.name),
            subtitle: Text(_status(file)),
            trailing: IconButton(
              onPressed: () => notifier.removeFile(file.id),
              tooltip: 'Stop sharing ${file.name}',
              icon: const Icon(Icons.close),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: notifier.shareFiles,
              icon: const Icon(Icons.add),
              label: const Text('Add files'),
            ),
          ),
        ),
      ],
    ),
  );
}

class _IncomingCard extends StatelessWidget {
  const _IncomingCard(this.transfer, this.notifier);

  final ReceivedTransfer transfer;
  final BrowserSessionNotifier notifier;

  static String _explain(TransferFailure? failure) => switch (failure) {
    TransferFailure.cancelled => 'Cancelled',
    TransferFailure.storageFull => 'Stopped: not enough free space',
    TransferFailure.storageFailed => 'Stopped: the file could not be saved',
    TransferFailure.connectionLost => 'Stopped: the connection was lost',
    _ => 'Stopped',
  };

  String _progress() {
    final received = transfer.receivedBytes;
    final total = transfer.totalBytes;
    final parts = ['${formatSize(received)} of ${formatSize(total)}'];
    final milliseconds = transfer.elapsed.inMilliseconds;
    // Early estimates jump around too much to be useful.
    if (received > 0 && milliseconds > 1000) {
      final speed = received * 1000 / milliseconds;
      parts
        ..add('${formatSize(speed.round())} per second')
        ..add(
          formatTimeLeft(
            Duration(seconds: ((total - received) / speed).round()),
          ),
        );
    }
    return parts.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final isReceiving = transfer.state == ReceivedState.receiving;
    return Card(
      child: ListTile(
        leading: Icon(switch (transfer.state) {
          ReceivedState.receiving => Icons.download,
          ReceivedState.saved => Icons.check_circle_outline,
          ReceivedState.stopped => Icons.error_outline,
        }),
        title: Text(transfer.title),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(switch (transfer.state) {
              ReceivedState.receiving => _progress(),
              ReceivedState.saved => 'Saved in Downloads, under FerryDrop',
              ReceivedState.stopped => _explain(transfer.failure),
            }),
            if (isReceiving) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: transfer.totalBytes == 0
                    ? null
                    : transfer.receivedBytes / transfer.totalBytes,
                semanticsLabel: 'Receiving ${transfer.title}',
              ),
            ],
          ],
        ),
        trailing: isReceiving
            ? IconButton(
                onPressed: () => notifier.cancelIncoming(transfer.id),
                tooltip: 'Cancel ${transfer.title}',
                icon: const Icon(Icons.close),
              )
            : null,
      ),
    );
  }
}

class _ConnectionHelp extends StatelessWidget {
  const _ConnectionHelp();

  @override
  Widget build(BuildContext context) => const ExpansionTile(
    title: Text('If the page does not open'),
    childrenPadding: EdgeInsets.fromLTRB(16, 0, 16, 16),
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('1. Check that both devices use the same Wi-Fi, not a guest one.'),
      SizedBox(height: 8),
      Text('2. Turn off any VPN on both devices.'),
      SizedBox(height: 8),
      Text(
        '3. Some Wi-Fi networks do not let devices reach each other. Stop '
        'sharing, turn on the hotspot of one device, connect the other to it '
        'and start again.',
      ),
    ],
  );
}

class _SecurityDetails extends StatelessWidget {
  const _SecurityDetails(this.fingerprint);

  final String fingerprint;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: const Text('Security details'),
    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'To be sure that nobody is in between, open the certificate in the '
        'browser and compare its SHA-256 fingerprint with this one:',
      ),
      const SizedBox(height: 8),
      SelectableText(
        [
          for (var i = 0; i < fingerprint.length; i += 4)
            fingerprint.substring(i, i + 4),
        ].join(' '),
        style: const TextStyle(fontFamily: 'monospace'),
      ),
    ],
  );
}
