import 'dart:async';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/device_platform.dart';
import '../questions/question_dialog.dart';
import '../settings/device_name_provider.dart';
import '../transfers/failure_text.dart';
import 'app_receiver.dart';
import 'discovery.dart';
import 'identity.dart';

/// Sends to other copies of FerryDrop.
final senderProvider = FutureProvider<BackgroundSender>(retry: (_, _) => null, (
  ref,
) async {
  final engine = await ref.watch(engineProvider.future);
  final discovery = ref.watch(discoveryProvider);
  late final BackgroundSender sender;
  return sender = engine.sender(
    identity: await ref.watch(identityProvider.future),
    deviceName: await ref.watch(deviceNameProvider.future),
    pairedDevices: ref.watch(pairedDevicesProvider.notifier),
    locate: (device) => _findAgain(discovery, sender, device),
  );
});

/// Where a paired [device] is now. A device often gets another address when it
/// returns to the Wi-Fi.
Future<PeerAddress?> _findAgain(
  Discovery discovery,
  BackgroundSender sender,
  PairedDevice device,
) async {
  try {
    final devices = await discovery
        .find()
        .firstWhere(
          (devices) => devices.any((d) => d.isOwnedBy(device.fingerprint)),
        )
        .timeout(const Duration(seconds: 6));
    final target = devices.firstWhere((d) => d.isOwnedBy(device.fingerprint));
    final found = await sender.identify(target.addresses, target.port);
    if (found.fingerprint != device.fingerprint) return null;
    return (host: found.host, port: found.port);
  } on Object {
    // Not found, or this system cannot search. The old address may still work.
    return null;
  }
}

/// Where a paired device answered.
typedef Peer = ({String host, int port, PairedDevice device});

enum PeerAction { sendFiles, sendText }

/// Connects to a device, pairs with it if necessary, and asks what to send.
/// Returns null if the user changes their mind.
///
/// With an [invite] from the device's QR code, nobody has to compare digits.
Future<(Peer, PeerAction)?> connectTo(
  BuildContext context,
  NearbyDevice device, {
  PairingInvite? invite,
}) => showDialog<(Peer, PeerAction)>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _ConnectDialog(device, invite, null),
);

/// Like [connectTo], but does not ask what to send.
Future<Peer?> connectOnly(
  BuildContext context,
  NearbyDevice device, {
  PairingInvite? invite,
}) async {
  Peer? peer;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ConnectDialog(device, invite, (found) => peer = found),
  );
  return peer;
}

/// Asks for the address of a device that cannot be found automatically. The
/// result has neither a name nor an ID.
Future<NearbyDevice?> askForAddress(BuildContext context) =>
    showDialog<NearbyDevice>(
      context: context,
      builder: (_) => const _AddressDialog(),
    );

/// Reads an address such as `192.168.1.20` or `192.168.1.20:5000`.
@visibleForTesting
NearbyDevice? parseAddress(String text) {
  final match = RegExp(r'^(\d{1,3}(?:\.\d{1,3}){3})(?::(\d{1,5}))?$')
      .firstMatch(text.trim());
  if (match == null) return null;
  final host = match[1]!;
  final port = int.parse(match[2] ?? '$preferredAppPort');
  final isValid =
      host.split('.').every((part) => int.parse(part) < 256) &&
      port > 0 &&
      port < 65536;
  if (!isValid) return null;
  return NearbyDevice(id: '', name: host, addresses: [host], port: port);
}

sealed class _Step {
  const _Step();
}

class _Connecting extends _Step {
  const _Connecting();
}

class _Comparing extends _Step {
  const _Comparing(this.attempt, {this.isWaiting = false});

  final BackgroundPairingAttempt attempt;

  /// Whether the user has said that the codes match, but the other person has
  /// not.
  final bool isWaiting;
}

class _Ready extends _Step {
  const _Ready(this.peer);

  final Peer peer;
}

class _Failed extends _Step {
  const _Failed(this.explanation, {this.canRetry = true});

  final String explanation;
  final bool canRetry;
}

class _ConnectDialog extends ConsumerStatefulWidget {
  const _ConnectDialog(this.target, this.invite, this.onReady);

  final NearbyDevice target;
  final PairingInvite? invite;

  /// Called instead of asking what to send.
  final ValueChanged<Peer>? onReady;

  @override
  ConsumerState<_ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends ConsumerState<_ConnectDialog> {
  _Step _step = const _Connecting();
  BackgroundPairingAttempt? _attempt;
  late String _name = widget.target.name;
  late FoundPeer _found;

  @override
  void initState() {
    super.initState();
    unawaited(_explainFailures(_connect));
  }

  @override
  void dispose() {
    unawaited(_attempt?.cancel());
    super.dispose();
  }

  void _show(_Step step) {
    if (mounted) setState(() => _step = step);
  }

  Future<void> _explainFailures(Future<void> Function() action) async {
    try {
      await action();
    } on TransferException catch (error) {
      _show(
        _Failed(
          error.failure == TransferFailure.connectionLost
              ? 'Could not reach $_name. Keep FerryDrop open on its screen, '
                    'use the same Wi-Fi on both devices, and turn off any VPN.'
              : '${explainFailure(error.failure)}.',
        ),
      );
    } on PlatformException {
      _show(const _Failed(secureStorageProblem));
    }
  }

  Future<void> _connect() async {
    final target = widget.target;
    final sender = await ref.read(senderProvider.future);
    final found = await sender.identify(target.addresses, target.port);
    final expected = widget.invite?.fingerprint ?? found.fingerprint;
    if (found.fingerprint != expected ||
        target.id.isNotEmpty && !target.isOwnedBy(found.fingerprint)) {
      throw const TransferException(TransferFailure.wrongDevice);
    }
    if (!mounted) return;
    _found = found;
    _name = found.name;
    final device = await ref
        .read(pairedDevicesProvider.notifier)
        .find(found.fingerprint);
    // A code always pairs again, so that the device showing it can close it.
    // Otherwise, the other device may have forgotten this one.
    if (widget.invite == null &&
        device != null &&
        await sender.isPaired(
          host: found.host,
          port: found.port,
          device: device,
        )) {
      _finish(device);
      return;
    }
    if (widget.invite case final invite?) {
      try {
        _finish(await sender.pairWithInvite(invite));
      } on TransferException catch (error) {
        if (error.failure != TransferFailure.notPaired) rethrow;
        _show(
          _Failed(
            'This QR code has expired or was already used. Show a new one on '
            '$_name, then scan again.',
            canRetry: false,
          ),
        );
      }
      return;
    }
    final attempt = await sender.pair(found.host, found.port);
    if (!mounted) {
      return await attempt.cancel();
    }
    _attempt = attempt;
    _show(_Comparing(attempt));
  }

  Future<void> _confirm(BackgroundPairingAttempt attempt) async {
    _show(_Comparing(attempt, isWaiting: true));
    final device = await attempt.confirm();
    _attempt = null;
    _finish(device);
  }

  void _finish(PairedDevice device) {
    final peer = (host: _found.host, port: _found.port, device: device);
    final onReady = widget.onReady;
    if (onReady == null) return _show(_Ready(peer));
    if (!mounted) return;
    onReady(peer);
    Navigator.of(context).pop();
  }

  void _retry() {
    // Otherwise trying again would only repeat the saved error.
    if (ref.read(identityProvider).hasError) ref.invalidate(identityProvider);
    if (ref.read(pairedDevicesProvider).hasError) {
      ref.invalidate(pairedDevicesProvider);
    }
    _show(const _Connecting());
    unawaited(_explainFailures(_connect));
  }

  @override
  Widget build(BuildContext context) {
    final close = TextButton(
      onPressed: () => Navigator.of(context).pop(),
      child: const Text('Cancel'),
    );
    return switch (_step) {
      _Connecting() => AlertDialog(
        title: Text('Connecting to $_name'),
        content: const LinearProgressIndicator(semanticsLabel: 'Connecting'),
        actions: [close],
      ),
      _Comparing(:final attempt, :final isWaiting) => AlertDialog(
        scrollable: true,
        title: Text('Pair with $_name'),
        content: PairingCode(
          attempt.code,
          explanation: isWaiting
              ? 'Now confirm it on $_name.'
              : 'Check that $_name shows the same code. You do this once for '
                    'each device.',
        ),
        actions: [
          close,
          FilledButton(
            onPressed: isWaiting
                ? null
                : () => _explainFailures(() => _confirm(attempt)),
            child: Text(isWaiting ? 'Waiting' : 'Codes match'),
          ),
        ],
      ),
      _Ready(:final peer) => AlertDialog(
        scrollable: true,
        title: Text('Send to $_name'),
        content: Column(
          children: [
            for (final (action, icon, label) in const [
              (PeerAction.sendFiles, Icons.file_copy_outlined, 'Files'),
              (PeerAction.sendText, Icons.notes, 'Text or link'),
            ])
              ListTile(
                leading: Icon(icon),
                title: Text(label),
                onTap: () => Navigator.of(context).pop((peer, action)),
              ),
          ],
        ),
        actions: [close],
      ),
      _Failed(:final explanation, :final canRetry) => AlertDialog(
        scrollable: true,
        title: const Text('Not connected'),
        content: Text(explanation),
        actions: [
          close,
          if (canRetry)
            FilledButton(onPressed: _retry, child: const Text('Try again')),
        ],
      ),
    };
  }
}

class _AddressDialog extends StatefulWidget {
  const _AddressDialog();

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  final _controller = TextEditingController();
  bool _isInvalid = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _connect() {
    final device = parseAddress(_controller.text);
    if (device == null) {
      setState(() => _isInvalid = true);
    } else {
      Navigator.of(context).pop(device);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Enter an address'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      autocorrect: false,
      keyboardType: TextInputType.url,
      decoration: InputDecoration(
        hintText: '192.168.1.20',
        helperText: 'The other device shows it under Receive.',
        helperMaxLines: 2,
        errorText: _isInvalid ? 'Copy all of it, including the dots.' : null,
        errorMaxLines: 2,
      ),
      onSubmitted: (_) => _connect(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _connect, child: const Text('Connect')),
    ],
  );
}
