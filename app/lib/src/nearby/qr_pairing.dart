import 'dart:async';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/device_platform.dart';
import '../sharing/qr_code.dart';
import 'app_receiver.dart';
import 'identity.dart';

/// Scans the QR code that another copy of FerryDrop shows. Explains what is
/// wrong and returns null if that fails.
Future<PairingInvite?> scanInvite(
  ScaffoldMessengerState messenger,
  DevicePlatform platform,
) async {
  String problem;
  try {
    final text = await platform.scanQrCode();
    if (text == null) return null;
    return PairingInvite.parse(text);
  } on PlatformException catch (error) {
    problem = error.code == 'denied'
        ? 'Allow FerryDrop to use the camera in the system settings.'
        : 'The camera does not work. Choose the device from the list instead.';
  } on FormatException {
    problem =
        'That is not a pairing code. Scan the one that FerryDrop shows on the '
        'other device.';
  }
  messenger.showSnackBar(SnackBar(content: Text(problem)));
  return null;
}

/// Shows a QR code until another device has scanned it.
Future<void> showInvite(
  BuildContext context, {
  String instructions =
      'On the other phone, open Send in FerryDrop and choose Scan a QR code. '
      'After that, both devices can send to each other.',
}) => showDialog<void>(
  context: context,
  builder: (_) => _InviteDialog(instructions),
);

class _InviteDialog extends ConsumerStatefulWidget {
  const _InviteDialog(this.instructions);

  final String instructions;

  @override
  ConsumerState<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends ConsumerState<_InviteDialog> {
  /// Codes work for five minutes, so this one is never too old.
  static const _renewal = Duration(minutes: 4);

  late final Timer _timer;
  String? _invite;

  @override
  void initState() {
    super.initState();
    unawaited(_renew());
    _timer = Timer.periodic(_renewal, (_) => _renew());
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _renew() async {
    final invite = await ref.read(appReceiverProvider.notifier).createInvite();
    if (mounted) setState(() => _invite = invite);
  }

  void _close([String? pairedWith]) {
    if (pairedWith != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Paired with $pairedWith')));
    }
    final route = ModalRoute.of(context)!;
    final navigator = Navigator.of(context);
    // A question can be on top of this dialog.
    route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
  }

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(pairedDevicesProvider, (before, now) {
        final known = before?.value ?? const [];
        final device = now.value?.lastOrNull;
        if (device != null && !known.contains(device)) _close(device.name);
      })
      // The code holds the address, which is different on another network.
      ..listen(appReceiverProvider, (_, status) {
        status is ReceiverOff ? _close() : unawaited(_renew());
      });
    return AlertDialog(
      scrollable: true,
      title: const Text('Pair with a QR code'),
      content: SizedBox(
        width: 280,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_invite case final invite?)
              QrCodeView(data: invite, label: 'QR code for pairing')
            else
              const AspectRatio(aspectRatio: 1),
            const SizedBox(height: 16),
            Text(widget.instructions),
          ],
        ),
      ),
      actions: [TextButton(onPressed: _close, child: const Text('Close'))],
    );
  }
}
