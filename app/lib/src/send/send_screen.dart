import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../common/section_card.dart';
import '../nearby/connect_dialog.dart';
import '../nearby/discovery.dart';
import '../nearby/identity.dart';
import '../nearby/qr_pairing.dart';
import '../platform/device_platform.dart';
import '../sharing/browser_session.dart';
import '../sharing/browser_session_view.dart';
import '../texts/text_dialog.dart';
import '../transfers/failure_text.dart';
import '../transfers/transfer_cards.dart';
import '../transfers/transfers.dart';

class SendScreen extends ConsumerWidget {
  const SendScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => BrowserSessionView(
    whenOff: (problem) => CardList(
      children: [
        const TransferCards(isIncoming: false),
        const _NearbyCard(),
        SectionCard(
          title: 'A device without FerryDrop',
          message: 'It opens the files in its browser. Nothing to install.',
          problem: problem,
          actions: [
            OutlinedButton.icon(
              onPressed: ref.read(browserSessionProvider.notifier).shareFiles,
              icon: const Icon(Icons.language),
              label: const Text('Send to a browser'),
            ),
          ],
        ),
      ],
    ),
  );
}

class _NearbyCard extends ConsumerWidget {
  const _NearbyCard();

  Future<void> _sendTo(
    BuildContext context,
    WidgetRef ref,
    NearbyDevice target, {
    PairingInvite? invite,
  }) async {
    // Read now, because the user may be on another screen by the time they
    // have chosen their files.
    final messenger = ScaffoldMessenger.of(context);
    final platform = ref.read(devicePlatformProvider);
    final transfers = ref.read(transfersProvider.notifier);
    final senderReady = ref.read(senderProvider.future);

    final choice = await connectTo(context, target, invite: invite);
    if (choice == null) return;
    final ((:host, :port, :device), action) = choice;
    final sender = await senderReady;
    switch (action) {
      case PeerAction.sendFiles:
        final files = await platform.pickFiles();
        if (files.isEmpty) return;
        final id = newTransferId();
        Future<OutgoingTransfer> send() => sender.send(
          host: host,
          port: port,
          device: device,
          files: files,
          id: id,
        );
        transfers.trackOutgoing(await send(), sendAgain: send);
      case PeerAction.sendText:
        if (!context.mounted) return;
        final text = await askForText(context, recipient: device.name);
        if (text == null) return;
        String result;
        try {
          await sender.sendText(
            host: host,
            port: port,
            device: device,
            text: text,
          );
          result = 'Sent to ${device.name}';
        } on TransferException catch (error) {
          result = 'Not sent. ${explainFailure(error.failure)}.';
        }
        messenger.showSnackBar(SnackBar(content: Text(result)));
    }
  }

  Future<void> _scan(BuildContext context, WidgetRef ref) async {
    final invite = await scanInvite(
      ScaffoldMessenger.of(context),
      ref.read(devicePlatformProvider),
    );
    if (invite == null || !context.mounted) return;
    final target = NearbyDevice(
      id: NearbyDevice.idOf(invite.fingerprint),
      name: 'the other device',
      addresses: invite.hosts,
      port: invite.port,
    );
    await _sendTo(context, ref, target, invite: invite);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nearby = ref.watch(nearbyDevicesProvider);
    final paired = ref.watch(pairedDevicesProvider).value ?? const [];
    final devices = nearby.value ?? const [];
    return SectionCard(
      title: 'Nearby devices',
      message: switch (nearby) {
        AsyncError() =>
          'This device cannot search for others. You can still enter an '
              'address.',
        _ when devices.isEmpty =>
          'Looking for devices. Open FerryDrop on the other one, and use the '
              'same Wi-Fi.',
        _ => null,
      },
      actions: [
        if (ref.watch(devicePlatformProvider).canScan)
          TextButton.icon(
            onPressed: () => _scan(context, ref),
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Scan a QR code'),
          ),
        TextButton.icon(
          onPressed: () async {
            final target = await askForAddress(context);
            if (target == null || !context.mounted) return;
            await _sendTo(context, ref, target);
          },
          icon: const Icon(Icons.dialpad),
          label: const Text('Enter an address'),
        ),
      ],
      children: [
        for (final device in devices)
          ListTile(
            leading: const Icon(Icons.devices),
            title: Text(device.name),
            subtitle: Text(
              paired.any((p) => device.isOwnedBy(p.fingerprint))
                  ? 'Paired'
                  : 'New device',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _sendTo(context, ref, device),
          ),
      ],
    );
  }
}
