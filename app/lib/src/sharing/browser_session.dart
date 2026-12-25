import 'dart:async';
import 'dart:io';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../history/history.dart';
import '../platform/device_platform.dart';
import '../platform/keep_awake.dart';
import '../questions/questions.dart';
import '../settings/device_name_provider.dart';
import '../texts/received_texts.dart';
import '../transfers/transfers.dart';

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
    this.texts = const {},
  });

  /// How a browser can connect, or null if the code has been used or has ended.
  final ({List<String> urls, String code, String link})? invite;

  /// The browser that is connected, or null.
  final String? browserName;
  final String fingerprint;
  final List<SharedFile> files;

  /// The texts that the browser shows, by ID.
  final Map<String, String> texts;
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

class BrowserSessionNotifier extends Notifier<BrowserSession> {
  BackgroundBrowserShare? _share;

  /// Changes whenever sharing starts or stops, because a last change can still
  /// arrive from a share that is stopping.
  int _session = 0;

  /// The files that a browser has downloaded completely.
  final _downloaded = <String>{};

  DevicePlatform get _platform => ref.read(devicePlatformProvider);

  @override
  BrowserSession build() {
    ref.onDispose(() => unawaited(_share?.stop()));
    return const SessionOff();
  }

  /// Lets the user choose files, then offers them to the browser.
  Future<void> shareFiles() async {
    final files = await _platform.pickFiles();
    if (files.isEmpty) return;
    if (_share == null) await start();
    await _share?.addFiles(files);
  }

  /// Starts sharing, if it is not running yet.
  Future<void> start() async {
    if (state is! SessionOff) return;
    state = const SessionStarting();
    final session = ++_session;
    _downloaded.clear();
    final questions = ref.read(questionProvider.notifier);
    try {
      final folder = await _platform.receivedFilesFolder();
      final addresses = await ref.read(localAddressesProvider)();
      final engine = await ref.read(engineProvider.future);
      _share = await engine.startBrowserShare(
        deviceName: await ref.read(deviceNameProvider.future),
        destination: folder,
        addresses: addresses,
        onOffer: (offer) => questions.ask(OfferQuestion(offer)),
        onTransfer: ref.read(transfersProvider.notifier).trackIncoming,
        onText: ref.read(receivedTextsProvider.notifier).add,
        onChange: (share) {
          if (session != _session) return;
          _remember(share);
          _show(share);
        },
        freeSpace: freeSpaceOf(_platform, folder),
      );
      await ref.read(keepAwakeProvider).start(this);
    } on SocketException {
      state = const SessionOff(
        problem:
            'Connect this device to Wi-Fi or turn on its hotspot, then try '
            'again. The other device must use the same one.',
      );
    } on FileSystemException {
      state = const SessionOff(problem: storageProblem);
    }
  }

  Future<void> stop() async {
    final share = _share;
    if (share == null) return;
    _share = null;
    _session++;
    state = const SessionOff();
    await share.stop();
    await ref.read(keepAwakeProvider).stop(this);
  }

  void createInvite() => unawaited(_share?.createInvite());

  void removeFile(String id) => unawaited(_share?.removeFile(id));

  void addText(String text) => unawaited(_share?.addText(text));

  void removeText(String id) => unawaited(_share?.removeText(id));

  void _remember(BrowserShareState share) {
    if (!ref.mounted) return;
    for (final (:id, :name, :size, :sentBytes) in share.files) {
      if (size == 0 || sentBytes < size || !_downloaded.add(id)) continue;
      unawaited(
        ref
            .read(historyProvider.notifier)
            .save(
              HistoryEntry(
                id: 'browser ${share.fingerprint} $id',
                isIncoming: false,
                deviceName: share.browserName ?? 'a browser',
                title: name.split('/').last,
                fileCount: 1,
                totalBytes: size,
                time: DateTime.now(),
                state: HistoryState.done,
              ),
            ),
      );
    }
  }

  void _show(BrowserShareState share) {
    if (!ref.mounted) return;
    state = SessionOn(
      invite: share.invite,
      browserName: share.browserName,
      fingerprint: share.fingerprint,
      texts: share.texts,
      files: [
        for (final (:id, :name, :size, :sentBytes) in share.files)
          SharedFile(id: id, name: name, size: size, sentBytes: sentBytes),
      ],
    );
  }
}
