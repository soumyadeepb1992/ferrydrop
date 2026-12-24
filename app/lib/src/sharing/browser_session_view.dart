import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../common/format.dart';
import '../common/section_card.dart';
import '../texts/received_texts.dart';
import '../texts/text_dialog.dart';
import '../transfers/transfer_cards.dart';
import 'browser_session.dart';
import 'qr_code.dart';

/// Shows a running session, or something else when there is none.
class BrowserSessionView extends ConsumerWidget {
  const BrowserSessionView({required this.whenOff, super.key});

  /// Gets the reason if a session could not start.
  final Widget Function(String? problem) whenOff;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      switch (ref.watch(browserSessionProvider)) {
        SessionOff(:final problem) => whenOff(problem),
        SessionStarting() => const Center(
          child: CircularProgressIndicator(semanticsLabel: 'Starting'),
        ),
        final SessionOn session => _RunningSession(
          session,
          ref.read(browserSessionProvider.notifier),
        ),
      };
}

class _RunningSession extends StatelessWidget {
  const _RunningSession(this.session, this.notifier);

  final SessionOn session;
  final BrowserSessionNotifier notifier;

  @override
  Widget build(BuildContext context) => CardList(
    children: [
      if (session.invite case final invite?)
        _InviteCard(invite)
      else
        _ConnectionCard(session.browserName, notifier),
      const TransferCards(isIncoming: true),
      const TransferCards(isIncoming: false),
      const ReceivedTextCards(),
      _OutgoingCard(session, notifier),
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

/// The files and texts that the browser can get.
class _OutgoingCard extends StatelessWidget {
  const _OutgoingCard(this.session, this.notifier);

  final SessionOn session;
  final BrowserSessionNotifier notifier;

  static String _status(SharedFile file) {
    final size = formatSize(file.size);
    if (file.sentBytes == 0) return size;
    if (file.sentBytes >= file.size) return '$size, sent';
    return '${formatSize(file.sentBytes)} of $size sent';
  }

  @override
  Widget build(BuildContext context) => SectionCard(
    title: session.files.isEmpty && session.texts.isEmpty
        ? 'You are not sending anything yet'
        : 'The browser can see',
    actions: [
      TextButton.icon(
        onPressed: notifier.shareFiles,
        icon: const Icon(Icons.add),
        label: const Text('Add files'),
      ),
      TextButton.icon(
        onPressed: () async {
          final text = await askForText(context, recipient: 'the browser');
          if (text != null) notifier.addText(text);
        },
        icon: const Icon(Icons.notes),
        label: const Text('Add text'),
      ),
    ],
    children: [
      for (final file in session.files)
        ListTile(
          title: Text(file.name),
          subtitle: Text(_status(file)),
          trailing: IconButton(
            onPressed: () => notifier.removeFile(file.id),
            tooltip: 'Stop sharing ${file.name}',
            icon: const Icon(Icons.close),
          ),
        ),
      for (final MapEntry(key: id, value: text) in session.texts.entries)
        ListTile(
          title: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: const Text('Text'),
          trailing: IconButton(
            onPressed: () => notifier.removeText(id),
            tooltip: 'Stop sharing this text',
            icon: const Icon(Icons.close),
          ),
        ),
    ],
  );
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
