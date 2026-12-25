import 'dart:async';
import 'dart:io';

import '../browser_share.dart';
import '../device_identity.dart';
import '../incoming_transfer.dart';
import '../paired_device.dart';
import '../pairing.dart';
import '../receiver.dart';
import '../receiver_requests.dart';
import '../sendable_file.dart';
import '../sender.dart';
import 'background_transfers.dart';
import 'worker.dart';

/// Runs the engine in its own isolate.
///
/// The isolate that draws the screens would slow transfers down, by up to eight
/// times on Linux, and transfers would make the screens stutter.
///
/// Functions such as `freeSpace` and [SendableFile.open] also run there, on a
/// copy of everything they refer to.
class BackgroundEngine {
  BackgroundEngine._(this._worker) : _transfers = TransferMirrors(_worker);

  /// Runs [setUp] in the new isolate before anything else.
  static Future<BackgroundEngine> start({void Function()? setUp}) async =>
      BackgroundEngine._(await Worker.start(setUp));

  final Worker _worker;
  final TransferMirrors _transfers;

  /// See [Receiver]. Uses any free port if [preferredPort] is taken.
  Future<BackgroundReceiver> startReceiver({
    required DeviceIdentity identity,
    required String deviceName,
    required PairedDevices pairedDevices,
    required Directory destination,
    required int preferredPort,
    required Future<bool> Function(PairingRequest request) onPairing,
    required Future<bool> Function(IncomingOffer offer) onOffer,
    required void Function(IncomingTransfer transfer) onTransfer,
    required void Function(String senderName, String text) onText,
    Future<int?> Function()? freeSpace,
    Directory? phoneStorage,
  }) async {
    final devices = _PairedDevicesHost(pairedDevices);
    final host = ReceivingHost(
      transfers: _transfers,
      onOffer: onOffer,
      onTransfer: onTransfer,
      onText: onText,
    );
    final pairings = QuestionRelay<_PairingDetails>(
      (details, withdrawn) => onPairing(
        PairingRequest(
          deviceName: details.deviceName,
          code: details.code,
          withdrawn: withdrawn,
        ),
      ),
    );
    void close() {
      devices.close();
      host.close();
      pairings.function.close();
    }

    try {
      final (id, port) = await _startReceiver(
        _worker,
        (
          identity: identity,
          deviceName: deviceName,
          destination: destination,
          preferredPort: preferredPort,
          freeSpace: freeSpace,
          phoneStorage: phoneStorage,
        ),
        devices.remote,
        host.remote,
        pairings.function.remote,
      );
      return BackgroundReceiver._(_worker, id, port, close);
    } on Object {
      close();
      rethrow;
    }
  }

  static Future<(int, int)> _startReceiver(
    Worker worker,
    _ReceiverSettings settings,
    _RemotePairedDevices devices,
    RemoteReceivingHost host,
    RemoteFunction<(int, _PairingDetails?), bool> pairings,
  ) => worker.run(() async {
    final receiver = Receiver(
      identity: settings.identity,
      deviceName: settings.deviceName,
      pairedDevices: devices,
      destination: settings.destination,
      onPairing: (request) => askHost(pairings, (
        deviceName: request.deviceName,
        code: request.code,
      ), request.withdrawn),
      onOffer: host.onOffer,
      onTransfer: host.onTransfer,
      onText: host.onText,
      freeSpace: settings.freeSpace,
      phoneStorage: settings.phoneStorage,
    );
    try {
      await receiver.start(port: settings.preferredPort);
    } on SocketException {
      await receiver.start();
    }
    return (_receivers.add(receiver), receiver.port);
  });

  /// See [BrowserShare].
  Future<BackgroundBrowserShare> startBrowserShare({
    required String deviceName,
    required Directory destination,
    required List<InternetAddress> addresses,
    required Future<bool> Function(IncomingOffer offer) onOffer,
    required void Function(IncomingTransfer transfer) onTransfer,
    required void Function(String senderName, String text) onText,
    required void Function(BrowserShareState state) onChange,
    Future<int?> Function()? freeSpace,
  }) async {
    final host = ReceivingHost(
      transfers: _transfers,
      onOffer: onOffer,
      onTransfer: onTransfer,
      onText: onText,
    );
    final changes = HostFunction<BrowserShareState, void>(onChange);
    void close() {
      host.close();
      changes.close();
    }

    try {
      final id = await _startBrowserShare(
        _worker,
        (
          deviceName: deviceName,
          destination: destination,
          addresses: addresses,
          freeSpace: freeSpace,
        ),
        host.remote,
        changes.remote,
      );
      return BackgroundBrowserShare._(_worker, id, close);
    } on Object {
      close();
      rethrow;
    }
  }

  static Future<int> _startBrowserShare(
    Worker worker,
    _BrowserShareSettings settings,
    RemoteReceivingHost host,
    RemoteFunction<BrowserShareState, void> changes,
  ) => worker.run(() async {
    late final BrowserShare share;
    Timer? next;
    share = BrowserShare(
      deviceName: settings.deviceName,
      destination: settings.destination,
      onOffer: host.onOffer,
      onTransfer: host.onTransfer,
      onText: host.onText,
      freeSpace: settings.freeSpace,
      onChange: () => next ??= Timer(reportInterval, () {
        next = null;
        unawaited(changes(_describe(share)));
      }),
    );
    await share.start(addresses: settings.addresses);
    unawaited(changes(_describe(share)));
    return _shares.add(share);
  });

  static BrowserShareState _describe(BrowserShare share) => (
    invite: switch (share.invite) {
      final invite? => (
        urls: invite.urls,
        code: invite.code,
        link: invite.link,
      ),
      null => null,
    },
    browserName: share.browserName,
    fingerprint: share.fingerprint,
    texts: share.texts,
    files: [
      for (final MapEntry(key: id, value: file) in share.files.entries)
        (
          id: id,
          name: file.path,
          size: file.size,
          sentBytes: share.sentBytes(id),
        ),
    ],
  );

  /// See [Sender].
  BackgroundSender sender({
    required DeviceIdentity identity,
    required String deviceName,
    required PairedDevices pairedDevices,
    Future<PeerAddress?> Function(PairedDevice device)? locate,
  }) => BackgroundSender._(_worker, _transfers, (
    identity: identity,
    deviceName: deviceName,
    locate: locate == null
        ? null
        : HostFunction<PairedDevice, PeerAddress?>(locate).remote,
    devices: _PairedDevicesHost(pairedDevices).remote,
  ));
}

// These live in the worker.
final _receivers = Registry<Receiver>();
final _shares = Registry<BrowserShare>();
final _attempts = Registry<PairingAttempt>();

typedef _PairingDetails = ({String deviceName, String code});

typedef _ReceiverSettings = ({
  DeviceIdentity identity,
  String deviceName,
  Directory destination,
  int preferredPort,
  Future<int?> Function()? freeSpace,
  Directory? phoneStorage,
});

typedef _BrowserShareSettings = ({
  String deviceName,
  Directory destination,
  List<InternetAddress> addresses,
  Future<int?> Function()? freeSpace,
});

typedef BrowserShareState = ({
  ({List<String> urls, String code, String link})? invite,
  String? browserName,
  String fingerprint,
  Map<String, String> texts,
  List<({String id, String name, int size, int sentBytes})> files,
});

class BackgroundReceiver {
  BackgroundReceiver._(this._worker, this._id, this.port, this._close);

  final Worker _worker;
  final int _id;
  final void Function() _close;
  final int port;

  Future<void> rename(String deviceName) => _rename(_worker, _id, deviceName);

  static Future<void> _rename(Worker worker, int id, String name) =>
      worker.run(() => _receivers[id]?.deviceName = name);

  /// See [Receiver.createInvite]. Fails if the receiver has stopped.
  Future<PairingInvite> createInvite(List<String> hosts) =>
      _createInvite(_worker, _id, hosts);

  static Future<PairingInvite> _createInvite(
    Worker worker,
    int id,
    List<String> hosts,
  ) => worker.run(() => _receivers[id]!.createInvite(hosts: hosts));

  Future<void> stop() async {
    await _stop(_worker, _id);
    _close();
  }

  static Future<void> _stop(Worker worker, int id) =>
      worker.run(() => _receivers.remove(id)?.stop());
}

class BackgroundBrowserShare {
  BackgroundBrowserShare._(this._worker, this._id, this._close);

  final Worker _worker;
  final int _id;
  final void Function() _close;

  Future<void> createInvite() =>
      _run(_worker, _id, (share) => share.createInvite());

  Future<void> addFiles(List<SendableFile> files) =>
      _run(_worker, _id, (share) => share.addFiles(files));

  Future<void> removeFile(String fileId) =>
      _run(_worker, _id, (share) => share.removeFile(fileId));

  Future<void> addText(String text) =>
      _run(_worker, _id, (share) => share.addText(text));

  Future<void> removeText(String textId) =>
      _run(_worker, _id, (share) => share.removeText(textId));

  Future<void> stop() async {
    await _stop(_worker, _id);
    _close();
  }

  static Future<void> _run(
    Worker worker,
    int id,
    void Function(BrowserShare share) action,
  ) => worker.run(() {
    if (_shares[id] case final share?) action(share);
  });

  static Future<void> _stop(Worker worker, int id) =>
      worker.run(() => _shares.remove(id)?.stop());
}

typedef _SenderSettings = ({
  DeviceIdentity identity,
  String deviceName,
  RemoteFunction<PairedDevice, PeerAddress?>? locate,
  _RemotePairedDevices devices,
});

/// See [Sender].
class BackgroundSender {
  BackgroundSender._(this._worker, this._transfers, this._settings);

  final Worker _worker;
  final TransferMirrors _transfers;
  final _SenderSettings _settings;

  static Future<R> _run<R>(
    Worker worker,
    _SenderSettings settings,
    FutureOr<R> Function(Sender sender) action,
  ) => worker.run(
    () => action(
      Sender(
        identity: settings.identity,
        deviceName: settings.deviceName,
        locate: settings.locate?.call,
        pairedDevices: settings.devices,
      ),
    ),
  );

  Future<FoundPeer> identify(List<String> hosts, int port) =>
      _run(_worker, _settings, (sender) => sender.identify(hosts, port));

  Future<bool> isPaired({
    required String host,
    required int port,
    required PairedDevice device,
  }) => _run(
    _worker,
    _settings,
    (sender) => sender.isPaired(host: host, port: port, device: device),
  );

  Future<void> sendText({
    required String host,
    required int port,
    required PairedDevice device,
    required String text,
  }) => _run(
    _worker,
    _settings,
    (sender) =>
        sender.sendText(host: host, port: port, device: device, text: text),
  );

  Future<PairedDevice> pairWithInvite(PairingInvite invite) =>
      _run(_worker, _settings, (sender) => sender.pairWithInvite(invite));

  Future<BackgroundPairingAttempt> pair(String host, int port) async {
    final (id, code) = await _pair(_worker, _settings, host, port);
    return BackgroundPairingAttempt._(_worker, id, code);
  }

  static Future<(int, String)> _pair(
    Worker worker,
    _SenderSettings settings,
    String host,
    int port,
  ) => _run(worker, settings, (sender) async {
    final attempt = await sender.pair(host, port);
    return (_attempts.add(attempt), attempt.code);
  });

  Future<OutgoingTransfer> send({
    required String host,
    required int port,
    required PairedDevice device,
    required List<SendableFile> files,
    String? id,
    bool isMove = false,
  }) async {
    final transferId = id ?? newTransferId();
    final number = await _send(_worker, _settings, _transfers.reports.remote, (
      id: transferId,
      isMove: isMove,
      host: host,
      port: port,
      device: device,
      files: files,
    ));
    return _transfers.outgoing(number, transferId, device, files);
  }

  static Future<int> _send(
    Worker worker,
    _SenderSettings settings,
    RemoteFunction<(int, TransferReport), void> reports,
    ({
      String id,
      bool isMove,
      String host,
      int port,
      PairedDevice device,
      List<SendableFile> files,
    })
    request,
  ) => _run(worker, settings, (sender) {
    final transfer = sender.send(
      host: request.host,
      port: request.port,
      device: request.device,
      files: request.files,
      id: request.id,
      isMove: request.isMove,
    );
    return reportTransfer(
      report: reports,
      progress: transfer.progress,
      describe: () => (
        bytes: transfer.sentBytes,
        resumedBytes: transfer.resumedBytes,
        skippedFiles: transfer.skippedFiles,
        isAccepted: transfer.isAccepted,
        isReconnecting: transfer.isReconnecting,
        end: null,
      ),
      done: transfer.done.then((_) => const []),
      cancel: transfer.cancel,
    );
  });
}

/// See [PairingAttempt].
class BackgroundPairingAttempt {
  BackgroundPairingAttempt._(this._worker, this._id, this.code);

  final Worker _worker;
  final int _id;
  final String code;

  Future<PairedDevice> confirm() => _confirm(_worker, _id);

  static Future<PairedDevice> _confirm(Worker worker, int id) =>
      worker.run(() async {
        try {
          return await _attempts[id]!.confirm();
        } finally {
          _attempts.remove(id);
        }
      });

  Future<void> cancel() => _cancel(_worker, _id);

  static Future<void> _cancel(Worker worker, int id) =>
      worker.run(() => _attempts[id]?.cancel());
}

/// Lets the worker use the list of devices that the host keeps.
class _PairedDevicesHost {
  _PairedDevicesHost(PairedDevices devices)
    : _find = HostFunction(devices.find),
      _save = HostFunction(devices.save);

  final HostFunction<String, PairedDevice?> _find;
  final HostFunction<PairedDevice, void> _save;

  late final remote = _RemotePairedDevices(_find.remote, _save.remote);

  void close() {
    _find.close();
    _save.close();
  }
}

class _RemotePairedDevices implements PairedDevices {
  const _RemotePairedDevices(this._find, this._save);

  final RemoteFunction<String, PairedDevice?> _find;
  final RemoteFunction<PairedDevice, void> _save;

  @override
  Future<PairedDevice?> find(String fingerprint) => _find(fingerprint);

  @override
  Future<void> save(PairedDevice device) => _save(device);
}
