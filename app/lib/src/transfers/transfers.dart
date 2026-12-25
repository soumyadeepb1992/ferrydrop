import 'dart:async';
import 'dart:io';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../common/format.dart';
import '../history/history.dart';
import '../platform/device_platform.dart';
import '../platform/keep_awake.dart';
import 'failure_text.dart';

/// Every transfer since the app opened, newest first, except for downloads by a
/// browser, which the browser itself controls.
final transfersProvider = NotifierProvider<TransfersNotifier, List<Transfer>>(
  TransfersNotifier.new,
);

enum TransferState {
  /// The other person has not accepted yet.
  waiting,
  moving,
  done,
  stopped,
}

class Transfer {
  const Transfer({
    required this.id,
    required this.isIncoming,
    required this.deviceName,
    required this.title,
    required this.totalBytes,
    this.movedBytes = 0,
    this.state = TransferState.moving,
    this.failure,
    this.elapsed = Duration.zero,
    this.resumedBytes = 0,
    this.isInterrupted = false,
    this.isChecking = false,
    this.fileCount = 1,
    this.paths = const [],
    this.canSendAgain = false,
    this.isMove = false,
    this.skippedFiles = 0,
  });

  final int id;
  final bool isIncoming;

  /// The device at the other end.
  final String deviceName;

  /// The file's name, or how many files there are.
  final String title;
  final int totalBytes;
  final int movedBytes;
  final TransferState state;
  final TransferFailure? failure;

  /// How long data has been moving.
  final Duration elapsed;

  /// The part of [movedBytes] that an earlier attempt had already moved.
  final int resumedBytes;

  /// Whether the connection was lost. The transfer continues by itself if the
  /// other device returns.
  final bool isInterrupted;

  /// Whether a continued transfer is still reading what had already arrived.
  final bool isChecking;
  final int fileCount;

  /// Where the received files are, once done.
  final List<String> paths;
  final bool canSendAgain;

  /// Whether this is part of a move to a new phone.
  final bool isMove;

  /// How many files of a move could not be read.
  final int skippedFiles;

  bool get isRunning =>
      state == TransferState.waiting || state == TransferState.moving;
}

class TransfersNotifier extends Notifier<List<Transfer>> {
  final _running = <_Tracked>[];
  Timer? _clock;

  @override
  List<Transfer> build() {
    ref.onDispose(() => _clock?.cancel());
    return const [];
  }

  void trackIncoming(IncomingTransfer transfer) {
    final platform = ref.read(devicePlatformProvider);
    _track(
      _Tracked(
        id: transfer.id,
        isIncoming: true,
        deviceName: transfer.senderName,
        names: [for (final file in transfer.plan.files) file.name],
        totalBytes: transfer.plan.totalBytes,
        movedBytes: () => transfer.receivedBytes,
        resumedBytes: () => transfer.resumedBytes,
        isAccepted: () => true,
        cancel: transfer.cancel,
        isMove: transfer.plan.isMove,
        skippedFiles: () => transfer.skippedFiles,
      ),
      transfer.progress,
      transfer.done.then((files) {
        unawaited(platform.showInGallery(files));
        return files;
      }),
    );
  }

  /// With [sendAgain], the user can try again after a failure.
  void trackOutgoing(
    OutgoingTransfer transfer, {
    Future<OutgoingTransfer> Function()? sendAgain,
    bool isMove = false,
  }) => _track(
    _Tracked(
      id: transfer.id,
      isIncoming: false,
      deviceName: transfer.device.name,
      names: [for (final file in transfer.files) file.path.split('/').last],
      totalBytes: transfer.totalBytes,
      movedBytes: () => transfer.sentBytes,
      resumedBytes: () => transfer.resumedBytes,
      isAccepted: () => transfer.isAccepted,
      isReconnecting: () => transfer.isReconnecting,
      cancel: transfer.cancel,
      sendAgain: sendAgain,
      isMove: isMove,
      skippedFiles: () => transfer.skippedFiles,
    ),
    transfer.progress,
    transfer.done.then((_) => const []),
  );

  /// Sends the rest of a stopped transfer.
  Future<void> sendAgain(int id) async {
    final stopped = _running[id];
    final sendAgain = stopped.sendAgain;
    if (sendAgain == null || stopped.isWaitingToSend) return;
    stopped.isWaitingToSend = true;
    try {
      trackOutgoing(
        await sendAgain(),
        sendAgain: sendAgain,
        isMove: stopped.isMove,
      );
    } finally {
      stopped.isWaitingToSend = false;
    }
  }

  void cancel(int id) => unawaited(_running[id].cancel());

  void _track(_Tracked tracked, Stream<int> progress, Future<List<File>> done) {
    // The same transfer, continuing after a long interruption.
    final stopped = _running.indexWhere(
      (other) => other.isContinuedBy(tracked),
    );
    stopped < 0 ? _running.add(tracked) : _running[stopped] = tracked;
    _clock ??= Timer.periodic(const Duration(seconds: 1), _checkInterruptions);
    final awake = ref.read(keepAwakeProvider);
    unawaited(awake.start(tracked));
    progress.listen((_) {
      tracked.noteProgress();
      _show();
    });
    unawaited(
      done
          .then(
            (files) => tracked.finish(TransferState.done, files: files),
            onError: (Object error) => tracked.finish(
              TransferState.stopped,
              failure: error is TransferException ? error.failure : null,
            ),
          )
          .then((_) {
            unawaited(awake.stop(tracked));
            _show();
            _remember(tracked);
          }),
    );
    _show();
    _remember(tracked);
  }

  /// A lost connection makes no sound, so silence has to be noticed.
  void _checkInterruptions(Timer clock) {
    if (_running.every((tracked) => tracked.hasEnded)) {
      clock.cancel();
      _clock = null;
    } else {
      _show();
    }
  }

  void _remember(_Tracked tracked) {
    if (!ref.mounted) return;
    unawaited(ref.read(historyProvider.notifier).save(tracked.toHistory()));
  }

  void _show() {
    if (!ref.mounted) return;
    state = [
      for (var id = _running.length - 1; id >= 0; id--)
        _running[id].describe(id),
    ];
  }
}

class _Tracked {
  _Tracked({
    required this.id,
    required this.isIncoming,
    required this.deviceName,
    required this.names,
    required this.totalBytes,
    required this.movedBytes,
    required this.resumedBytes,
    required this.isAccepted,
    required this.cancel,
    required this.isMove,
    required this.skippedFiles,
    this.isReconnecting,
    this.sendAgain,
  });

  /// A receiver cannot tell a lost connection from a slow one at once.
  static const _silence = Duration(seconds: 4);

  final String id;

  final bool isIncoming;
  final String deviceName;
  final List<String> names;
  final int totalBytes;
  final int Function() movedBytes;
  final int Function() resumedBytes;
  final bool Function() isAccepted;
  final Future<void> Function() cancel;
  final bool isMove;
  final int Function() skippedFiles;

  /// Null if only silence shows that the connection was lost.
  final bool Function()? isReconnecting;
  final Future<OutgoingTransfer> Function()? sendAgain;
  bool isWaitingToSend = false;

  final _watch = Stopwatch();
  final _sinceProgress = Stopwatch()..start();
  TransferState? _end;
  TransferFailure? _failure;
  List<File> _files = const [];
  DateTime _time = DateTime.now();

  bool get hasEnded => _end != null;

  bool isContinuedBy(_Tracked other) =>
      _end == TransferState.stopped &&
      id == other.id &&
      isIncoming == other.isIncoming &&
      deviceName == other.deviceName;

  void noteProgress() => _sinceProgress.reset();

  void finish(
    TransferState end, {
    TransferFailure? failure,
    List<File> files = const [],
  }) {
    _watch.stop();
    _end = end;
    _failure = failure;
    _files = files;
    _time = DateTime.now();
  }

  String get _title =>
      names.length == 1 ? names.single : formatFileCount(names.length);

  HistoryEntry toHistory() => HistoryEntry(
    // Not the ID alone, because the sender chooses it.
    id: '${isIncoming ? 'from' : 'to'} $deviceName $id',
    isIncoming: isIncoming,
    deviceName: deviceName,
    title: _title,
    fileCount: names.length,
    totalBytes: totalBytes,
    time: _time,
    state: switch (_end) {
      null => HistoryState.running,
      TransferState.done => HistoryState.done,
      _ => HistoryState.stopped,
    },
    failure: _failure,
    paths: [for (final file in _files.take(HistoryEntry.maxPaths)) file.path],
  );

  Transfer describe(int id) {
    final accepted = isAccepted();
    final isMoving = accepted && !hasEnded;
    final isSilent = isMoving && _sinceProgress.elapsed >= _silence;
    final moved = movedBytes();
    final resumed = resumedBytes();
    // Neither device sends anything while one of them checks what has already
    // arrived, which takes a while for a large file.
    final isChecking =
        isSilent &&
        switch (isReconnecting) {
          null => moved == resumed && resumed > 0,
          final isReconnecting => !isReconnecting(),
        };
    final isInterrupted =
        isMoving && !isChecking && (isReconnecting?.call() ?? isSilent);
    if (isMoving && !isChecking && !isInterrupted) {
      _watch.start();
    } else {
      _watch.stop();
    }
    return Transfer(
      id: id,
      isIncoming: isIncoming,
      deviceName: deviceName,
      title: _title,
      totalBytes: totalBytes,
      movedBytes: moved,
      state: _end ?? (accepted ? TransferState.moving : TransferState.waiting),
      failure: _failure,
      elapsed: _watch.elapsed,
      resumedBytes: resumed,
      isInterrupted: isInterrupted,
      isMove: isMove,
      skippedFiles: skippedFiles(),
      isChecking: isChecking,
      fileCount: names.length,
      paths: [for (final file in _files) file.path],
      canSendAgain:
          _end == TransferState.stopped &&
          sendAgain != null &&
          canSendAgain(_failure),
    );
  }
}
