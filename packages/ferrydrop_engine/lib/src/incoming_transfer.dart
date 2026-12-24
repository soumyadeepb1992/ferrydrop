import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'file_names.dart';
import 'protocol.dart';
import 'sha256_builder.dart';
import 'transfer_plan.dart';

/// A transfer that the user accepted and that is now arriving.
abstract interface class IncomingTransfer {
  /// The name that the sender gave itself.
  String get senderName;
  TransferPlan get plan;

  int get receivedBytes;

  /// Emits [receivedBytes] every time it changes, which can be thousands of
  /// times a second.
  Stream<int> get progress;

  /// The saved files, once all of them have arrived and been verified.
  ///
  /// Fails with a [TransferException] if the transfer stops early. Files that
  /// were already verified are kept.
  Future<List<File>> get done;

  Future<void> cancel();
}

/// Writes an accepted transfer to disk.
///
/// Files first go to [_partial] and move to [_destination] once verified, so a
/// damaged or half-received file is never mistaken for a good one.
class IncomingTransferWriter implements IncomingTransfer {
  IncomingTransferWriter({
    required this.senderId,
    required this.senderName,
    required this.plan,
    required this._destination,
    required this._partial,
  }) {
    _files = [
      for (final (index, file) in plan.files.indexed)
        _IncomingFile(file, File(p.join(_partial.path, '$index.part'))),
    ];
    // The app may not be listening. The sender is told about failures anyway.
    _done.future.ignore();
  }

  /// Tells senders apart. Only this one may continue the transfer.
  final String senderId;
  @override
  final String senderName;
  @override
  final TransferPlan plan;

  final Directory _destination;
  final Directory _partial;
  late final List<_IncomingFile> _files;
  final _progress = StreamController<int>.broadcast();
  final _done = Completer<List<File>>();
  TransferFailure? _failure;

  /// When the sender was last heard from.
  DateTime lastActivity = DateTime.now();

  @override
  int get receivedBytes => _files.fold(0, (sum, file) => sum + file.received);

  @override
  Stream<int> get progress => _progress.stream;

  @override
  Future<List<File>> get done => _done.future;

  bool get isStopped => _failure != null || _done.isCompleted;

  @override
  Future<void> cancel() => stop(TransferFailure.cancelled);

  Future<void> stop(TransferFailure failure) async {
    if (isStopped) return;
    _failure = failure;
    for (final file in _files) {
      await file.interrupt();
    }
    await _deletePartial();
    // The last file may have been saved in the meantime.
    if (_done.isCompleted) return;
    _done.completeError(TransferException(failure));
    await _progress.close();
  }

  /// What the sender needs in order to continue.
  Future<List<Json>> status() async {
    // After a lost connection, the old request can linger, still delivering data
    // that was on its way. End it, so that the position stays as reported.
    for (final file in _files) {
      await file.interrupt();
    }
    _checkActive();
    return [
      for (final file in _files)
        {'received': file.received, 'done': file.saved != null},
    ];
  }

  /// Appends [body], which must start at [offset], to a file.
  Future<void> write(int index, int offset, Stream<List<int>> body) async {
    final file = _file(index);
    _checkActive();
    if (file.saved != null || offset != file.received) {
      throw const TransferException(TransferFailure.outOfStep);
    }
    await _partial.create(recursive: true);
    var total = receivedBytes;
    await file.append(body, (count) {
      lastActivity = DateTime.now();
      total += count;
      if (!_progress.isClosed) _progress.add(total);
    });
    _checkActive();
  }

  /// Verifies a fully received file and moves it into place.
  Future<void> finish(int index, String sha256) async {
    final file = _file(index);
    _checkActive();
    // The sender repeats the request if it did not hear the first answer.
    if (file.saved != null) return;
    if (file.isBusy || file.received != file.offer.size) {
      throw const TransferException(TransferFailure.outOfStep);
    }
    file.isBusy = true;
    try {
      if (file.checksum.close() != sha256) {
        await file.reset();
        throw const TransferException(TransferFailure.corrupted);
      }
      file.saved = await _moveIntoPlace(file);
    } finally {
      file.isBusy = false;
    }
    if (_files.every((file) => file.saved != null) && !isStopped) {
      await _deletePartial();
      if (_done.isCompleted) return;
      _done.complete([for (final file in _files) file.saved!]);
      await _progress.close();
    }
  }

  void _checkActive() {
    if (_failure case final failure?) throw TransferException(failure);
    lastActivity = DateTime.now();
  }

  _IncomingFile _file(int index) {
    if (index < 0 || index >= _files.length) {
      throw const FormatException('No such file');
    }
    return _files[index];
  }

  Future<File> _moveIntoPlace(_IncomingFile file) async {
    // An empty file arrives without any data, so nothing has created it.
    await file.part.create(recursive: true);
    final folder = Directory(
      p.joinAll([
        _destination.path,
        ...file.offer.path.take(file.offer.path.length - 1),
      ]),
    );
    await folder.create(recursive: true);

    // Android hides files that belong to other apps, so a name can look free
    // and still be taken.
    final taken = <String>{};
    while (true) {
      final name = availableFileName(
        file.offer.name,
        (name) =>
            taken.contains(name) ||
            FileSystemEntity.typeSync(
                  p.join(folder.path, name),
                  followLinks: false,
                ) !=
                FileSystemEntityType.notFound,
      );
      final target = File(p.join(folder.path, name));
      try {
        // Claims the name. Renaming alone would replace a file that another
        // program created since the check above.
        await target.create(exclusive: true);
      } on PathExistsException {
        taken.add(name);
        continue;
      }
      try {
        return await file.part.rename(target.path);
      } on FileSystemException {
        await target.delete();
        rethrow;
      }
    }
  }

  Future<void> _deletePartial() async {
    try {
      await _partial.delete(recursive: true);
    } on FileSystemException {
      // Never created, or still held open. The receiver clears leftovers when
      // it starts.
    }
  }
}

class _IncomingFile {
  _IncomingFile(this.offer, this.part);

  final OfferedFile offer;
  final File part;

  /// Always matches the first [received] bytes of [part].
  var checksum = Sha256Builder();
  int received = 0;
  File? saved;
  bool isBusy = false;

  StreamIterator<List<int>>? _incoming;
  Completer<void>? _stopped;

  Future<void> append(
    Stream<List<int>> body,
    void Function(int count) onReceived,
  ) async {
    if (isBusy) throw const TransferException(TransferFailure.outOfStep);
    isBusy = true;
    final stopped = _stopped = Completer<void>();
    final incoming = _incoming = StreamIterator(body);
    RandomAccessFile? output;
    try {
      output = await part.open(mode: FileMode.append);
      // A failed write can leave bytes that were never counted.
      await output.setPosition(received);
      while (await incoming.moveNext()) {
        final chunk = incoming.current;
        await output.writeFrom(chunk);
        checksum.add(chunk);
        received += chunk.length;
        onReceived(chunk.length);
      }
    } finally {
      await incoming.cancel();
      await output?.close();
      _incoming = null;
      isBusy = false;
      stopped.complete();
    }
  }

  /// Ends an [append] that is still running, keeping what it has written.
  Future<void> interrupt() async {
    final stopped = _stopped;
    await _incoming?.cancel();
    await stopped?.future;
  }

  Future<void> reset() async {
    await part.delete();
    checksum = Sha256Builder();
    received = 0;
  }
}
