import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../common/section_card.dart';
import '../move/move_screen.dart';
import '../nearby/app_receiver.dart';
import '../nearby/qr_pairing.dart';
import '../settings/device_name_provider.dart';
import '../sharing/browser_session.dart';
import '../sharing/browser_session_view.dart';
import '../texts/received_texts.dart';
import '../transfers/transfer_cards.dart';
import '../transfers/transfers.dart';

class ReceiveScreen extends ConsumerWidget {
  const ReceiveScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => BrowserSessionView(
    whenOff: (problem) => CardList(
      children: [
        const TransferCards(isIncoming: true),
        const ReceivedTextCards(),
        const _VisibilityCard(),
        SectionCard(
          title: 'A device without FerryDrop',
          message: 'It sends the files from its browser. Nothing to install.',
          problem: problem,
          actions: [
            OutlinedButton.icon(
              onPressed: ref.read(browserSessionProvider.notifier).start,
              icon: const Icon(Icons.language),
              label: const Text('Receive from a browser'),
            ),
          ],
        ),
        const MoveCard(),
      ],
    ),
  );
}

class _VisibilityCard extends ConsumerWidget {
  const _VisibilityCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(deviceNameProvider).value ?? 'this device';
    final status = ref.watch(appReceiverProvider);
    final notifier = ref.read(appReceiverProvider.notifier);
    // Turning it off would cut off a file that is arriving.
    final isBusy = ref.watch(
      transfersProvider.select(
        (all) => all.any((t) => t.isIncoming && t.isRunning),
      ),
    );
    return SectionCard(
      title: 'From another FerryDrop app',
      problem: status is ReceiverOff ? status.problem : null,
      actions: [
        if (status is ReceiverOff && status.problem != null)
          TextButton(
            onPressed: () => notifier.setVisible(true),
            child: const Text('Try again'),
          ),
        if (status case ReceiverOn(addresses: [_, ...]))
          TextButton.icon(
            onPressed: () => showInvite(context),
            icon: const Icon(Icons.qr_code),
            label: const Text('Show a QR code'),
          ),
      ],
      children: [
        SwitchListTile(
          title: const Text('Ready to receive'),
          subtitle: Text(switch (status) {
            ReceiverOff() => 'Other devices cannot find this one.',
            ReceiverStarting() => 'Starting',
            ReceiverOn(addresses: []) =>
              'Connect this device to Wi-Fi or turn on its hotspot.',
            ReceiverOn(isAnnounced: true) =>
              'Keep the app open. Others can find it as "$name".',
            ReceiverOn() =>
              'Keep the app open. Others must type the address below.',
          }),
          value: status is! ReceiverOff,
          onChanged: status is ReceiverStarting || isBusy
              ? null
              : notifier.setVisible,
        ),
        if (status case ReceiverOn(
          :final port,
          addresses: [final address, ...],
        ))
          ListTile(
            title: const Text('Address'),
            subtitle: SelectableText(
              port == preferredAppPort ? address : '$address:$port',
            ),
          ),
      ],
    );
  }
}
