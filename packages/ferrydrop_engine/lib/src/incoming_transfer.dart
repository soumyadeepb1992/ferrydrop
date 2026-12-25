import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'file_names.dart';
import 'move.dart';
import 'protocol.dart';
import 'request_handling.dart';
import 'sha256_builder.dart';
import 'transfer_plan.dart';
import 'unfinished_transfer.dart';

/// A transfer that the user accepted and that is now arriving.
abstract interface class IncomingTransfer {
  /// Stays the same if the transfer continues after a long interruption.
  String get id;

  /// The name that the sender gave itself.
  String get senderName;
  TransferPlan get plan;

  int get receivedBytes;

  /// The part of [receivedBytes] that was already here at the start, from an
  /// earlier attempt.
  int get resumedBytes;

  /// Emits [receivedBytes] every time it changes, which can be thousands of
  /// times a second. It goes back when a file has to be sent again.
  Stream<int> get progress;

  /// The saved files, once all of them have arrived and been verified.
  ///
  /// Fails with a [TransferException] if the transfer stops early. Files that
  /// were already verified are kept.
  Future<List<File>> get done;

  Future<void> cancel();

  /// How many files of a move the sender could not read.
  int get skippedFiles;
}

/// Writes an accepted transfer to disk.
///
/// Files first go to [_partial] and move to [_destination] once verified, so a
/// damaged or half-received file is never mistaken for a good one.
class IncomingTransferWriter implements IncomingTransfer {
  IncomingTransferWriter._({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.plan,
    required this._destination,
    required this._partial,
    required this._record,
    required this._phoneStorage,
  }) {
    _files = [
      for (final (index, file) in plan.files.indexed)
        _IncomingFile(file, _part(_partial, index)),
    ];
    // The app may not be listening. The sender is told about failures anyway.
    _done.future.ignore();
  }

  /// Starts a transfer. With a [record], it continues from what an earlier
  /// attempt left behind, and can itself be continued later.
  static Future<IncomingTransferWriter> open({
    required String id,
    required String senderId,
    required String senderName,
    required TransferPlan plan,
    required Directory destination,
    required Directory partial,
    Directory? phoneStorage,
    UnfinishedTransfer? record,
  }) async {
    final transfer = IncomingTransferWriter._(
      id: id,
      senderId: senderId,
      senderName: senderName,
      plan: plan,
      destination: destination,
      partial: partial,
      record: record,
      phoneStorage: phoneStorage,
    );
    if (record != null) {
      for (final (index, file) in transfer._files.indexed) {
        file.saved = _findMoved(plan, file.offer, destination, phoneStorage);
        if (file.saved != null) {
          file.received = file.offer.size;
        } else {
          await file.findEarlierData(record, index);
        }
      }
      await record.accept(id);
      transfer
        ..resumedBytes = transfer.receivedBytes
        .._startReadingBack();
      await transfer._completeIfDone();
    }
    return transfer;
  }

  /// Counts what an earlier attempt left behind.
  static Future<int> countEarlierBytes(
    UnfinishedTransfer record,
    TransferPlan plan,
    Directory destination,
    Directory? phoneStorage,
  ) async {
    var total = 0;
    for (final (index, offer) in plan.files.indexed) {
      if (_findMoved(plan, offer, destination, phoneStorage) != null) {
        total += offer.size;
        continue;
      }
      final file = _IncomingFile(offer, _part(record.folder, index));
      await file.findEarlierData(record, index);
      total += file.received;
    }
    return total;
  }

  /// The copy of [offer] that an earlier move put in one of [places].
  ///
  /// The same place, size and time are enough, as for most backup programs.
  /// Reading a phone full of photos again would take hours. It lets a move be
  /// repeated for new photos only.
  static File? _findMoved(
    TransferPlan plan,
    OfferedFile offer,
    Directory destination,
    Directory? phoneStorage,
  ) {
    final modified = offer.modified;
    if (!plan.isMove || modified == null) return null;
    for (final place in [
      if (canPutBack(offer)) ?phoneStorage,
      // Also has what Android refused in the other place.
      destination,
    ]) {
      final folder = p.joinAll([
        place.path,
        ...offer.path.take(offer.path.length - 1),
      ]);
      File? found;
      // It has another name if a different file already had this one.
      availableFileName(offer.name, (name) {
        final file = File(p.join(folder, name));
        final stat = file.statSync();
        if (stat.type == FileSystemEntityType.notFound) return false;
        final isSame =
            stat.type == FileSystemEntityType.file &&
            stat.size == offer.size &&
            // Some file systems store only every other second.
            stat.modified.difference(modified).abs() <
                const Duration(seconds: 3);
        if (isSame) found = file;
        return !isSame;
      });
      if (found != null) return found;
    }
    return null;
  }

  static File _part(Directory partial, int index) =>
      File(p.join(partial.path, '$index.part'));

  /// Identifies the transfer to the sender.
  @override
  final String id;

  /// Tells senders apart. Only this one may continue the transfer.
  final String senderId;
  @override
  final String senderName;
  @override
  final TransferPlan plan;

  final Directory _destination;
  final Directory _partial;
  final Directory? _phoneStorage;
  final UnfinishedTransfer? _record;
  late final List<_IncomingFile> _files;
  final _progress = StreamController<int>.broadcast();
  final _done = Completer<List<File>>();
  TransferFailure? _failure;
  bool _isReadingBack = false;
  @override
  int resumedBytes = 0;

  /// When the sender was last heard from.
  DateTime lastActivity = DateTime.now();

  @override
  int get receivedBytes => _files.fold(0, (sum, file) => sum + file.received);

  @override
  Stream<int> get progress => _progress.stream;

  @override
  Future<List<File>> get done => _done.future;

  /// Whether the sender is still there. After a lost connection, a request can
  /// linger without delivering anything.
  bool get isReceiving {
    if (isStopped) return false;
    final silence = DateTime.now().difference(lastActivity);
    return silence <
        (_files.any((file) => file.isBusy)
            ? const Duration(seconds: 5)
            // Between two files.
            : const Duration(milliseconds: 500));
  }

  @override
  int get skippedFiles => _files.where((file) => file.isSkipped).length;

  bool get isStopped => _failure != null || _done.isCompleted;

  @override
  Future<void> cancel() => stop(TransferFailure.cancelled, keepsData: false);

  /// Why the transfer stopped early, if it did.
  TransferFailure? get failure => _failure;

  Directory get partial => _partial;

  /// Checksums need the whole file, so the part that was already here has to be
  /// read once.
  void _startReadingBack() {
    if (_files.every((file) => !file.needsReadingBack)) return;
    _isReadingBack = true;
    unawaited(() async {
      try {
        for (final file in _files) {
          await file.readBack(() => isStopped);
        }
      } on FileSystemException catch (error) {
        await stop(storageFailureOf(error));
      } finally {
        _isReadingBack = false;
      }
    }());
  }

  /// Ends the transfer. Unless [keepsData] is false, it can continue later if
  /// what was received is worth keeping.
  Future<void> stop(TransferFailure failure, {bool keepsData = true}) async {
    if (isStopped) return;
    _failure = failure;
    for (final file in _files) {
      await file.interrupt();
    }
    if (!keepsData || _record == null) await _deletePartial();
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
    if (_isReadingBack) throw const TransferException(TransferFailure.busy);
    return [
      for (final file in _files)
        {'received': file.received, 'done': file.isDone},
    ];
  }

  /// Appends [body], which must start at [offset], to a file.
  Future<void> write(int index, int offset, Stream<List<int>> body) async {
    final file = _file(index);
    _checkActive();
    if (_isReadingBack || file.isDone || offset != file.received) {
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
    if (file.isDone) return;
    if (_isReadingBack || file.isBusy || file.received != file.offer.size) {
      throw const TransferException(TransferFailure.outOfStep);
    }
    file.isBusy = true;
    try {
      final actual = file.earlier?.sha256 ?? file.checksum.close();
      if (actual != sha256) {
        final wasResumed = file.isResumed;
        await file.reset();
        if (!_progress.isClosed) _progress.add(receivedBytes);
        // The start came from an earlier attempt, and the original may have
        // changed since. The sender sends all of it once more.
        throw TransferException(
          wasResumed ? TransferFailure.outOfStep : TransferFailure.corrupted,
        );
      }
      if (file.earlier case final earlier?) {
        file.saved = File(earlier.path);
      } else {
        final saved = await _moveIntoPlace(file);
        await _record?.addSaved(index, saved, sha256);
        file.saved = saved;
      }
    } finally {
      file.isBusy = false;
    }
    await _completeIfDone();
  }

  /// Goes on without a file that the sender could not read.
  Future<void> skip(int index) async {
    final file = _file(index);
    _checkActive();
    if (!plan.isMove) throw const FormatException('Every file is needed');
    if (file.isDone) return;
    // Part of it may still be arriving.
    await file.interrupt();
    if (_isReadingBack || file.isBusy) {
      throw const TransferException(TransferFailure.outOfStep);
    }
    await file.reset();
    file.isSkipped = true;
    if (!_progress.isClosed) _progress.add(receivedBytes);
    await _completeIfDone();
  }

  Future<void> _completeIfDone() async {
    if (isStopped || !_files.every((file) => file.isDone)) return;
    await _deletePartial();
    if (_done.isCompleted) return;
    _done.complete([for (final file in _files) ?file.saved]);
    await _progress.close();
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
    if (!plan.isMove) return _moveInto(_destination, file);
    if (file.offer.modified case final modified?) {
      try {
        // Galleries sort by it when a picture does not say when it was taken.
        await file.part.setLastModified(modified);
      } on FileSystemException {
        // Not worth failing for.
      }
    }
    final phoneStorage = _phoneStorage;
    if (phoneStorage != null && canPutBack(file.offer)) {
      try {
        return await _moveInto(phoneStorage, file);
      } on FileSystemException catch (error) {
        if (storageFailureOf(error) == TransferFailure.storageFull) rethrow;
        // Android allows only some kinds of files in some folders.
      }
    }
    return _moveInto(_destination, file);
  }

  Future<File> _moveInto(Directory place, _IncomingFile file) async {
    final folder = Directory(
      p.joinAll([
        place.path,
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

  /// Whether the sender could not read it.
  bool isSkipped = false;
  bool get isDone => saved != null || isSkipped;

  /// Whether some of the data came from an earlier attempt.
  bool isResumed = false;

  /// The copy that an earlier attempt saved. The sender still has to confirm
  /// that it is the same file.
  SavedFile? earlier;

  /// Finds what an earlier attempt left behind.
  Future<void> findEarlierData(UnfinishedTransfer record, int index) async {
    earlier = await record.findSaved(index, offer);
    if (earlier != null) {
      received = offer.size;
    } else {
      final stat = await part.stat();
      if (stat.type == FileSystemEntityType.file && stat.size <= offer.size) {
        received = stat.size;
      }
    }
    isResumed = received > 0;
  }

  bool get needsReadingBack => isResumed && earlier == null && !isDone;

  /// Brings [checksum] up to date with [part].
  Future<void> readBack(bool Function() isStopped) async {
    if (!needsReadingBack) return;
    await for (final chunk in part.openRead(0, received)) {
      if (isStopped()) return;
      checksum.add(chunk);
    }
  }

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
    if (await part.exists()) await part.delete();
    checksum = Sha256Builder();
    received = 0;
    isResumed = false;
    earlier = null;
  }
}
