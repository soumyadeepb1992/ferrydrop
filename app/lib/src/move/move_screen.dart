import 'dart:async';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../common/format.dart';
import '../common/section_card.dart';
import '../history/received_files.dart';
import '../nearby/app_receiver.dart';
import '../nearby/connect_dialog.dart';
import '../nearby/discovery.dart';
import '../nearby/qr_pairing.dart';
import '../platform/device_platform.dart';
import '../transfers/transfer_cards.dart';
import '../transfers/transfers.dart';
import 'move_items.dart';

/// Leads to [MoveScreen]. Takes no space on a computer.
class MoveCard extends ConsumerWidget {
  const MoveCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(devicePlatformProvider).canMove) {
      return const SizedBox.shrink();
    }
    return SectionCard(
      title: 'Move to a new phone',
      message:
          'Copies photos, videos, contacts and files from your old Android '
          'phone, into the same folders.',
      actions: [
        OutlinedButton.icon(
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const MoveScreen())),
          icon: const Icon(Icons.phonelink_setup),
          label: const Text('Start'),
        ),
      ],
    );
  }
}

enum _Role { oldPhone, newPhone }

/// Guides the user through a move, on either phone.
class MoveScreen extends ConsumerStatefulWidget {
  const MoveScreen({super.key});

  @override
  ConsumerState<MoveScreen> createState() => _MoveScreenState();
}

class _MoveScreenState extends ConsumerState<MoveScreen> {
  _Role? _role;

  /// The new phone, once this one is connected to it.
  Peer? _newPhone;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(switch (_role) {
        null => 'Move to a new phone',
        _Role.oldPhone => 'Old phone',
        _Role.newPhone => 'New phone',
      }),
    ),
    body: SafeArea(
      child: CardList(
        children: switch ((_role, _newPhone)) {
          (null, _) => [
            SectionCard(
              title: 'Which phone is this?',
              message:
                  'Open this page on both phones, on the same Wi-Fi. Nothing '
                  'is deleted from the old phone.',
              children: [
                for (final (role, icon, label, hint) in const [
                  (
                    _Role.oldPhone,
                    Icons.upload,
                    'My old phone',
                    'Choose what to copy from it',
                  ),
                  (
                    _Role.newPhone,
                    Icons.download,
                    'My new phone',
                    'Everything arrives here',
                  ),
                ])
                  ListTile(
                    leading: Icon(icon),
                    title: Text(label),
                    subtitle: Text(hint),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => setState(() => _role = role),
                  ),
              ],
            ),
            const SectionCard(
              title: 'What cannot move',
              message:
                  'Apps, chats, text messages, passwords and settings. Android '
                  'does not let apps such as FerryDrop read them.',
            ),
            const SizedBox(height: 8),
          ],
          (_Role.newPhone, _) => const [
            TransferCards(isIncoming: true, onlyMoves: true),
            _AddContactsCard(),
            _NewPhoneCard(),
          ],
          (_Role.oldPhone, null) => [
            const TransferCards(isIncoming: false, onlyMoves: true),
            _FindNewPhoneCard((peer) => setState(() => _newPhone = peer)),
          ],
          (_Role.oldPhone, final peer?) => [
            const TransferCards(isIncoming: false, onlyMoves: true),
            _ChooseCard(peer),
          ],
        },
      ),
    ),
  );
}

class _NewPhoneCard extends ConsumerWidget {
  const _NewPhoneCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(appReceiverProvider);
    final receiver = ref.read(appReceiverProvider.notifier);
    return SectionCard(
      title: 'Connect the old phone',
      message:
          'On the old phone, open FerryDrop, choose Move to a new phone, then '
          'My old phone, and scan the code shown here. Then keep both phones '
          'near each other, and charging if you can.',
      problem: switch (status) {
        ReceiverOff(:final problem) => problem ?? 'Receiving is turned off.',
        ReceiverOn(addresses: []) => 'Connect this phone to Wi-Fi first.',
        _ => null,
      },
      actions: [
        switch (status) {
          ReceiverOff() => FilledButton(
            onPressed: () => receiver.setVisible(true),
            child: const Text('Turn on receiving'),
          ),
          ReceiverOn(addresses: [_, ...]) => FilledButton.icon(
            onPressed: () => showInvite(
              context,
              instructions:
                  'On the old phone, choose My old phone, then Scan the code.',
            ),
            icon: const Icon(Icons.qr_code),
            label: const Text('Show the code'),
          ),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }
}

/// Appears once the contacts have arrived. The phone's contacts app adds them,
/// so FerryDrop never has to change any contacts.
class _AddContactsCard extends ConsumerWidget {
  const _AddContactsCard();

  static final _contacts = RegExp(r'^Contacts( \(\d+\))?\.vcf$');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = ref
        .watch(transfersProvider)
        .where((transfer) => transfer.isIncoming && transfer.isMove)
        .expand((transfer) => transfer.paths)
        .where((path) => _contacts.hasMatch(nameOf(path)))
        .firstOrNull;
    if (path == null) return const SizedBox.shrink();
    return SectionCard(
      title: 'One more step: your contacts',
      message:
          'Open them with your contacts app and confirm there. Adding them '
          'twice can create duplicates.',
      actions: [
        FilledButton.icon(
          onPressed: () => openReceivedFiles(
            context,
            ref.read(devicePlatformProvider),
            [path],
            fileCount: 1,
          ),
          icon: const Icon(Icons.person_add_alt),
          label: const Text('Add contacts'),
        ),
      ],
    );
  }
}

class _FindNewPhoneCard extends ConsumerWidget {
  const _FindNewPhoneCard(this.onFound);

  final ValueChanged<Peer> onFound;

  Future<void> _connect(
    BuildContext context,
    NearbyDevice device, {
    PairingInvite? invite,
  }) async {
    final peer = await connectOnly(context, device, invite: invite);
    if (peer != null) onFound(peer);
  }

  Future<void> _scan(BuildContext context, WidgetRef ref) async {
    final invite = await scanInvite(
      ScaffoldMessenger.of(context),
      ref.read(devicePlatformProvider),
    );
    if (invite == null || !context.mounted) return;
    await _connect(
      context,
      NearbyDevice.fromInvite(invite, name: 'the new phone'),
      invite: invite,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(nearbyDevicesProvider).value ?? const [];
    return SectionCard(
      title: 'Connect the new phone',
      message:
          'On the new phone, open FerryDrop, choose Move to a new phone, then '
          'My new phone, and show the code.',
      actions: [
        FilledButton.icon(
          onPressed: () => _scan(context, ref),
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Scan the code'),
        ),
        TextButton.icon(
          onPressed: () async {
            final device = await askForAddress(context);
            if (device == null || !context.mounted) return;
            await _connect(context, device);
          },
          icon: const Icon(Icons.dialpad),
          label: const Text('Enter an address'),
        ),
      ],
      children: [
        for (final device in devices)
          ListTile(
            leading: const Icon(Icons.smartphone),
            title: Text(device.name),
            subtitle: const Text('Connect without the code'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _connect(context, device),
          ),
      ],
    );
  }
}

class _ChooseCard extends ConsumerWidget {
  const _ChooseCard(this.newPhone);

  final Peer newPhone;

  Future<void> _start(WidgetRef ref, List<SendableFile> files) async {
    final transfers = ref.read(transfersProvider.notifier);
    final sender = await ref.read(senderProvider.future);
    final id = newTransferId();
    Future<OutgoingTransfer> send() => sender.send(
      host: newPhone.host,
      port: newPhone.port,
      device: newPhone.device,
      files: files,
      id: id,
      isMove: true,
    );
    transfers.trackOutgoing(await send(), sendAgain: send, isMove: true);
  }

  static String _describe(MoveItem item, ChosenItem? chosen) =>
      switch (chosen) {
        null => switch (item) {
          MoveItem.contacts =>
            'Sends all contacts on this phone to the new one',
          MoveItem.downloads => 'Tap to choose files',
          _ => 'Tap, then choose Use this folder',
        },
        ItemLoading() => 'Counting',
        ItemProblem(:final explanation) => explanation,
        ItemReady(:final contacts?) =>
          contacts == 1 ? '1 contact' : '$contacts contacts',
        ItemReady(:final files, :final totalBytes, :final folder) => [
          formatFileCount(files.length),
          formatSize(totalBytes),
          ?folder,
        ].join(', '),
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chosen = ref.watch(moveItemsProvider);
    final notifier = ref.read(moveItemsProvider.notifier);
    final files = filesToMove(chosen.values);
    final isBusy =
        chosen.values.any((item) => item is ItemLoading) ||
        ref.watch(
          transfersProvider.select(
            (all) => all.any((t) => t.isMove && !t.isIncoming && t.isRunning),
          ),
        );
    final isTooMuch = files.length > maxFiles;
    final total = files.fold(0, (sum, file) => sum + file.size);
    return SectionCard(
      title: 'Choose what to move',
      message:
          'To ${newPhone.device.name}. You can come back and move more later. '
          'What is already there is not copied again.',
      problem: isTooMuch
          ? 'This is more than $maxFiles files. Move some folders first, then '
                'the others.'
          : null,
      actions: [
        FilledButton.icon(
          onPressed: files.isEmpty || isTooMuch || isBusy
              ? null
              : () => unawaited(_start(ref, files)),
          icon: const Icon(Icons.upload),
          label: Text(
            files.isEmpty
                ? 'Move'
                : 'Move ${formatFileCount(files.length)}, ${formatSize(total)}',
          ),
        ),
      ],
      children: [
        for (final item in MoveItem.values)
          ListTile(
            leading: Icon(item.icon),
            title: Text(item.label),
            subtitle: Text(_describe(item, chosen[item])),
            onTap: () => notifier.choose(item),
            trailing: switch (chosen[item]) {
              ItemReady() => IconButton(
                onPressed: () => notifier.remove(item),
                tooltip: 'Do not move ${item.label}',
                icon: const Icon(Icons.close),
              ),
              ItemLoading() => const SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(semanticsLabel: 'Counting'),
              ),
              _ => const Icon(Icons.add),
            },
          ),
      ],
    );
  }
}
