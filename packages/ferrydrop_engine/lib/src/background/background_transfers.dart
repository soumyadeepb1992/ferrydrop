import 'dart:async';
import 'dart:io';

import '../incoming_transfer.dart';
import '../paired_device.dart';
import '../protocol.dart';
import '../receiver_requests.dart';
import '../sendable_file.dart';
import '../sender.dart';
import '../transfer_plan.dart';
import 'worker.dart';

/// Progress changes thousands of times a second, far more than a screen can
/// show.
const reportInterval = Duration(milliseconds: 200);

/// In the worker: ways to stop the running transfers.
final _cancels = Registry<Future<void> Function()>();

typedef TransferReport = ({
  int bytes,
  int resumedBytes,
  int skippedFiles,
  bool isAccepted,
  bool isReconnecting,

  /// Set only at the end.
  ({List<File> files, TransferFailure? failure})? end,
});

typedef IncomingStart = ({
  int id,
  String transferId,
  String senderName,
  TransferPlan plan,
  int resumedBytes,
});

/// In the worker: tells the host about a transfer until it ends.
int reportTransfer({
  required RemoteFunction<(int, TransferReport), void> report,
  required Stream<int> progress,
  required TransferReport Function() describe,
  required Future<List<File>> done,
  required Future<void> Function() cancel,
}) {
  final id = _cancels.add(cancel);
  Timer? next;
  void send([({List<File> files, TransferFailure? failure})? end]) {
    final now = describe();
    unawaited(
      report((
        id,
        (
          bytes: now.bytes,
          resumedBytes: now.resumedBytes,
          skippedFiles: now.skippedFiles,
          isAccepted: now.isAccepted,
          isReconnecting: now.isReconnecting,
          end: end,
        ),
      )),
    );
  }

  void end(List<File> files, TransferFailure? failure) {
    next?.cancel();
    _cancels.remove(id);
    send((files: files, failure: failure));
  }

  final updates = progress.listen(
    (_) => next ??= Timer(reportInterval, () {
      next = null;
      send();
    }),
  );
  done.then(
    (files) {
      updates.cancel();
      end(files, null);
    },
    onError: (Object error) {
      updates.cancel();
      end(
        const [],
        error is TransferException
            ? error.failure
            : TransferFailure.incompatible,
      );
    },
  );
  return id;
}

/// In the host: follows a transfer that runs in the worker.
class _Mirror {
  _Mirror(this._worker, this._id) {
    _done.future.ignore();
  }

  final Worker _worker;
  final int _id;
  final _progress = StreamController<int>.broadcast();
  final _done = Completer<List<File>>();
  TransferReport last = (
    bytes: 0,
    resumedBytes: 0,
    skippedFiles: 0,
    isAccepted: false,
    isReconnecting: false,
    end: null,
  );

  bool hasReport = false;

  void update(TransferReport report) {
    hasReport = true;
    last = report;
    _progress.add(report.bytes);
    if (report.end case (:final files, :final failure)) {
      unawaited(_progress.close());
      failure == null
          ? _done.complete(files)
          : _done.completeError(TransferException(failure));
    }
  }

  Future<void> cancel() => _cancel(_worker, _id);

  static Future<void> _cancel(Worker worker, int id) =>
      worker.run(() => _cancels[id]?.call());
}

/// In the host: every transfer that runs in the worker.
class TransferMirrors {
  TransferMirrors(this._worker);

  final Worker _worker;
  final _mirrors = <int, _Mirror>{};

  /// Called by the worker.
  late final reports = HostFunction<(int, TransferReport), void>((message) {
    final (id, report) = message;
    // The first report can arrive before the transfer itself is known.
    _find(id).update(report);
    if (report.end != null) _mirrors.remove(id);
  });

  _Mirror _find(int id) => _mirrors[id] ??= _Mirror(_worker, id);

  IncomingTransfer incoming(IncomingStart start) =>
      _MirroredIncoming(_find(start.id), start);

  OutgoingTransfer outgoing(
    int id,
    String transferId,
    PairedDevice device,
    List<SendableFile> files,
  ) => _MirroredOutgoing(_find(id), transferId, device, files);
}

class _MirroredIncoming implements IncomingTransfer {
  _MirroredIncoming(this._mirror, this._start);

  final _Mirror _mirror;
  final IncomingStart _start;

  @override
  String get id => _start.transferId;

  @override
  String get senderName => _start.senderName;

  @override
  TransferPlan get plan => _start.plan;

  @override
  int get receivedBytes =>
      _mirror.hasReport ? _mirror.last.bytes : _start.resumedBytes;

  @override
  int get resumedBytes => _start.resumedBytes;

  @override
  Stream<int> get progress => _mirror._progress.stream;

  @override
  Future<List<File>> get done => _mirror._done.future;

  @override
  int get skippedFiles => _mirror.last.skippedFiles;

  @override
  Future<void> cancel() => _mirror.cancel();
}

class _MirroredOutgoing implements OutgoingTransfer {
  _MirroredOutgoing(this._mirror, this.id, this.device, this.files);

  final _Mirror _mirror;

  @override
  final String id;

  @override
  final PairedDevice device;

  @override
  final List<SendableFile> files;

  @override
  late final int totalBytes = files.fold(0, (sum, file) => sum + file.size);

  @override
  int get sentBytes => _mirror.last.bytes;

  @override
  int get resumedBytes => _mirror.last.resumedBytes;

  @override
  bool get isAccepted => _mirror.last.isAccepted;

  @override
  bool get isReconnecting => _mirror.last.isReconnecting;

  @override
  Stream<int> get progress => _mirror._progress.stream;

  @override
  Future<void> get done => _mirror._done.future;

  @override
  int get skippedFiles => _mirror.last.skippedFiles;

  @override
  Future<void> cancel() => _mirror.cancel();
}

/// Passes the worker's questions to the user. A message without details means
/// that the question is withdrawn.
class QuestionRelay<T extends Object> {
  QuestionRelay(Future<bool> Function(T details, Future<void> withdrawn) ask) {
    function = HostFunction((message) async {
      final (id, details) = message;
      if (details == null) {
        _open.remove(id)?.complete();
        return false;
      }
      final withdrawn = _open[id] = Completer<void>();
      try {
        return await ask(details, withdrawn.future);
      } finally {
        _open.remove(id);
      }
    });
  }

  final _open = <int, Completer<void>>{};
  late final HostFunction<(int, T?), bool> function;
}

int _nextQuestion = 0;

/// In the worker: asks the user through the host.
Future<bool> askHost<T extends Object>(
  RemoteFunction<(int, T?), bool> relay,
  T details,
  Future<void> withdrawn,
) {
  final id = _nextQuestion++;
  unawaited(withdrawn.then((_) => relay((id, null))));
  return relay((id, details));
}

typedef OfferDetails = ({
  String senderName,
  TransferPlan plan,
  int receivedBytes,
});

/// The functions that receiving needs, whether from an app or from a browser.
class ReceivingHost {
  ReceivingHost({
    required TransferMirrors transfers,
    required Future<bool> Function(IncomingOffer offer) onOffer,
    required void Function(IncomingTransfer transfer) onTransfer,
    required void Function(String senderName, String text) onText,
  }) : _offers = QuestionRelay(
         (details, withdrawn) => onOffer(
           IncomingOffer(
             senderName: details.senderName,
             plan: details.plan,
             withdrawn: withdrawn,
             receivedBytes: details.receivedBytes,
           ),
         ),
       ),
       _transfers = HostFunction(
         (start) => onTransfer(transfers.incoming(start)),
       ),
       _texts = HostFunction((message) => onText(message.$1, message.$2)),
       _reports = transfers.reports;

  final QuestionRelay<OfferDetails> _offers;
  final HostFunction<IncomingStart, void> _transfers;
  final HostFunction<(String, String), void> _texts;
  final HostFunction<(int, TransferReport), void> _reports;

  late final remote = RemoteReceivingHost(
    _offers.function.remote,
    _transfers.remote,
    _texts.remote,
    _reports.remote,
  );

  void close() {
    _offers.function.close();
    _transfers.close();
    _texts.close();
  }
}

/// The worker's side of a [ReceivingHost].
class RemoteReceivingHost {
  const RemoteReceivingHost(
    this._offers,
    this._transfers,
    this._texts,
    this._reports,
  );

  final RemoteFunction<(int, OfferDetails?), bool> _offers;
  final RemoteFunction<IncomingStart, void> _transfers;
  final RemoteFunction<(String, String), void> _texts;
  final RemoteFunction<(int, TransferReport), void> _reports;

  Future<bool> onOffer(IncomingOffer offer) => askHost(_offers, (
    senderName: offer.senderName,
    plan: offer.plan,
    receivedBytes: offer.receivedBytes,
  ), offer.withdrawn);

  void onText(String senderName, String text) =>
      unawaited(_texts((senderName, text)));

  void onTransfer(IncomingTransfer transfer) {
    final id = reportTransfer(
      report: _reports,
      progress: transfer.progress,
      describe: () => (
        bytes: transfer.receivedBytes,
        resumedBytes: transfer.resumedBytes,
        skippedFiles: transfer.skippedFiles,
        isAccepted: true,
        isReconnecting: false,
        end: null,
      ),
      done: transfer.done,
      cancel: transfer.cancel,
    );
    unawaited(
      _transfers((
        id: id,
        transferId: transfer.id,
        senderName: transfer.senderName,
        plan: transfer.plan,
        resumedBytes: transfer.resumedBytes,
      )),
    );
  }
}
