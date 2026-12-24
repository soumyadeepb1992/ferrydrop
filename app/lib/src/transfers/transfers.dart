import 'dart:async';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../common/format.dart';
import '../platform/device_platform.dart';
import '../platform/keep_awake.dart';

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
  final Duration elapsed;

  bool get isRunning =>
      state == TransferState.waiting || state == TransferState.moving;
}

class TransfersNotifier extends Notifier<List<Transfer>> {
  final _running = <_Tracked>[];

  @override
  List<Transfer> build() => const [];

  void trackIncoming(IncomingTransfer transfer) {
    final platform = ref.read(devicePlatformProvider);
    _track(
      _Tracked(
        isIncoming: true,
        deviceName: transfer.senderName,
        names: [for (final file in transfer.plan.files) file.name],
        totalBytes: transfer.plan.totalBytes,
        movedBytes: () => transfer.receivedBytes,
        isAccepted: () => true,
        cancel: transfer.cancel,
      ),
      transfer.progress,
      transfer.done.then((files) => unawaited(platform.showInGallery(files))),
    );
  }

  void trackOutgoing(OutgoingTransfer transfer) => _track(
    _Tracked(
      isIncoming: false,
      deviceName: transfer.device.name,
      names: [for (final file in transfer.files) file.path.split('/').last],
      totalBytes: transfer.totalBytes,
      movedBytes: () => transfer.sentBytes,
      isAccepted: () => transfer.isAccepted,
      cancel: transfer.cancel,
    ),
    transfer.progress,
    transfer.done,
  );

  void cancel(int id) => unawaited(_running[id].cancel());

  void _track(_Tracked tracked, Stream<int> progress, Future<void> done) {
    _running.add(tracked);
    final awake = ref.read(keepAwakeProvider);
    unawaited(awake.start(tracked));
    progress.listen((_) => _show());
    unawaited(
      done
          .then(
            (_) => tracked.finish(TransferState.done),
            onError: (Object error) => tracked.finish(
              TransferState.stopped,
              error is TransferException ? error.failure : null,
            ),
          )
          .then((_) {
            unawaited(awake.stop(tracked));
            _show();
          }),
    );
    _show();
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
    required this.isIncoming,
    required this.deviceName,
    required this.names,
    required this.totalBytes,
    required this.movedBytes,
    required this.isAccepted,
    required this.cancel,
  });

  final bool isIncoming;
  final String deviceName;
  final List<String> names;
  final int totalBytes;
  final int Function() movedBytes;
  final bool Function() isAccepted;
  final Future<void> Function() cancel;

  final _watch = Stopwatch();
  TransferState? _end;
  TransferFailure? _failure;

  void finish(TransferState end, [TransferFailure? failure]) {
    _watch.stop();
    _end = end;
    _failure = failure;
  }

  Transfer describe(int id) {
    final accepted = isAccepted();
    if (accepted && _end == null) _watch.start();
    return Transfer(
      id: id,
      isIncoming: isIncoming,
      deviceName: deviceName,
      title: names.length == 1 ? names.single : formatFileCount(names.length),
      totalBytes: totalBytes,
      movedBytes: movedBytes(),
      state: _end ?? (accepted ? TransferState.moving : TransferState.waiting),
      failure: _failure,
      elapsed: _watch.elapsed,
    );
  }
}
