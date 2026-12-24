import 'dart:async';
import 'dart:io';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/device_platform.dart';
import '../settings/device_name_provider.dart';

final browserSessionProvider =
    NotifierProvider<BrowserSessionNotifier, BrowserSession>(
      BrowserSessionNotifier.new,
    );

/// Finds the addresses to share on. Tests replace it.
final localAddressesProvider = Provider((ref) => localAddresses);

/// What the screens show about sharing with a browser.
sealed class BrowserSession {
  const BrowserSession();
}

class SessionOff extends BrowserSession {
  const SessionOff({this.problem});

  /// Why sharing could not start, for the user to read.
  final String? problem;
}

class SessionStarting extends BrowserSession {
  const SessionStarting();
}

class SessionOn extends BrowserSession {
  const SessionOn({
    required this.fingerprint,
    this.invite,
    this.browserName,
    this.files = const [],
    this.incoming = const [],
    this.offer,
  });

  /// How a browser can connect, or null if the code has been used or has ended.
  final ({List<String> urls, String code, String link})? invite;

  /// The browser that is connected, or null.
  final String? browserName;
  final String fingerprint;
  final List<SharedFile> files;
  final List<ReceivedTransfer> incoming;

  /// Files that the browser wants to send, waiting for an answer.
  final IncomingOffer? offer;
}

class SharedFile {
  const SharedFile({
    required this.id,
    required this.name,
    required this.size,
    this.sentBytes = 0,
  });

  final String id;
  final String name;
  final int size;
  final int sentBytes;
}

enum ReceivedState { receiving, saved, stopped }

class ReceivedTransfer {
  const ReceivedTransfer({
    required this.id,
    required this.title,
    required this.totalBytes,
    required this.receivedBytes,
    this.state = ReceivedState.receiving,
    this.failure,
    this.elapsed = Duration.zero,
  });

  final int id;

  /// The file's name, or how many files there are.
  final String title;
  final int totalBytes;
  final int receivedBytes;
  final ReceivedState state;
  final TransferFailure? failure;
  final Duration elapsed;
}

class BrowserSessionNotifier extends Notifier<BrowserSession> {
  BrowserShare? _share;
  final _incoming = <_Incoming>[];
  ({IncomingOffer offer, Completer<bool> answer})? _question;
  Timer? _refresh;

  DevicePlatform get _platform => ref.read(devicePlatformProvider);

  @override
  BrowserSession build() {
    ref.onDispose(() {
      _refresh?.cancel();
      unawaited(_share?.stop());
    });
    return const SessionOff();
  }

  /// Lets the user choose files, then offers them to the browser.
  Future<void> shareFiles() async {
    final files = await _platform.pickFiles();
    if (files.isEmpty) return;
    if (_share == null) await start();
    _share?.addFiles(files);
  }

  /// Starts sharing, if it is not running yet.
  Future<void> start() async {
    if (state is! SessionOff) return;
    state = const SessionStarting();
    try {
      final folder = await _platform.receivedFilesFolder();
      final share = BrowserShare(
        deviceName: await ref.read(deviceNameProvider.future),
        destination: folder,
        onOffer: _ask,
        onTransfer: _track,
        onChange: _scheduleRefresh,
        freeSpace: () => _platform.freeSpace(folder),
      );
      await share.start(addresses: await ref.read(localAddressesProvider)());
      _share = share;
      await _platform.startKeepingAwake();
      _show();
    } on SocketException {
      state = const SessionOff(
        problem:
            'Connect this device to Wi-Fi or turn on its hotspot, then try '
            'again. The other device must use the same one.',
      );
    } on FileSystemException {
      state = const SessionOff(
        problem:
            'FerryDrop cannot save files to Downloads. Allow it to use '
            'storage in the system settings, then try again.',
      );
    }
  }

  Future<void> stop() async {
    final share = _share;
    if (share == null) return;
    _share = null;
    _refresh?.cancel();
    _refresh = null;
    state = const SessionOff();
    await share.stop();
    _incoming.clear();
    await _platform.stopKeepingAwake();
  }

  void createInvite() => _share?.createInvite();

  void removeFile(String id) => _share?.removeFile(id);

  void answerOffer({required bool accept}) {
    _question?.answer.complete(accept);
    _question = null;
    _show();
  }

  void cancelIncoming(int id) =>
      unawaited(_incoming.firstWhere((t) => t.id == id).transfer.cancel());

  Future<bool> _ask(IncomingOffer offer) {
    final question = _question = (offer: offer, answer: Completer<bool>());
    unawaited(
      offer.withdrawn.then((_) {
        if (_question != question) return;
        _question = null;
        _show();
      }),
    );
    _show();
    return question.answer.future;
  }

  void _track(IncomingTransfer transfer) {
    final incoming = _Incoming(_incoming.length, transfer);
    _incoming.insert(0, incoming);
    transfer.progress.listen((_) => _scheduleRefresh());
    unawaited(
      transfer.done.then(
        (files) async {
          incoming.finish(ReceivedState.saved);
          _show();
          await _platform.showInGallery(files);
        },
        onError: (Object error) {
          incoming.finish(ReceivedState.stopped);
          if (error is TransferException) incoming.failure = error.failure;
          _show();
        },
      ),
    );
    _show();
  }

  /// Progress arrives thousands of times a second, far more than a screen can
  /// show.
  void _scheduleRefresh() =>
      _refresh ??= Timer(const Duration(milliseconds: 200), () {
        _refresh = null;
        _show();
      });

  void _show() {
    final share = _share;
    if (share == null || !ref.mounted) return;
    final invite = share.invite;
    state = SessionOn(
      invite: invite == null
          ? null
          : (urls: invite.urls, code: invite.code, link: invite.link),
      browserName: share.browserName,
      fingerprint: share.fingerprint,
      offer: _question?.offer,
      files: [
        for (final MapEntry(key: id, value: file) in share.files.entries)
          SharedFile(
            id: id,
            name: file.path,
            size: file.size,
            sentBytes: share.sentBytes(id),
          ),
      ],
      incoming: [for (final incoming in _incoming) incoming.describe()],
    );
  }
}

class _Incoming {
  _Incoming(this.id, this.transfer);

  final int id;
  final IncomingTransfer transfer;
  final _watch = Stopwatch()..start();
  ReceivedState _state = ReceivedState.receiving;
  TransferFailure? failure;

  void finish(ReceivedState state) {
    _watch.stop();
    _state = state;
  }

  ReceivedTransfer describe() {
    final files = transfer.plan.files;
    return ReceivedTransfer(
      id: id,
      title: files.length == 1 ? files.single.name : '${files.length} files',
      totalBytes: transfer.plan.totalBytes,
      receivedBytes: transfer.receivedBytes,
      state: _state,
      failure: failure,
      elapsed: _watch.elapsed,
    );
  }
}
