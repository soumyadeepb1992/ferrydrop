import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'hex.dart';
import 'incoming_transfer.dart';
import 'protocol.dart';
import 'receiver_requests.dart';
import 'request_handling.dart';
import 'transfer_plan.dart';
import 'unfinished_transfer.dart';

/// Handles offers and the transfers that follow, whether they come from another
/// FerryDrop app or from a browser. The caller has already checked who is
/// asking.
class TransferInbox {
  TransferInbox({
    required this.destination,
    required this.onOffer,
    required this.onTransfer,
    required this.freeSpace,
    required this.answerTimeout,
    required this.idleTimeout,
    this.keepsUnfinished = false,
    this.phoneStorage,
  });

  final Directory destination;
  final Future<bool> Function(IncomingOffer offer) onOffer;
  final void Function(IncomingTransfer transfer) onTransfer;
  final Future<int?> Function()? freeSpace;
  final Duration answerTimeout;
  final Duration idleTimeout;

  /// Whether a transfer that lost its connection can continue later. That needs
  /// a `senderId` that stays the same.
  final bool keepsUnfinished;

  /// The phone's shared storage, for putting moved files back in their folders.
  /// Null on a computer.
  final Directory? phoneStorage;

  /// How long unfinished transfers are kept.
  static const _keepFor = Duration(days: 7);

  /// The folders of the running transfers. An app can receive from another app
  /// and from a browser at the same time, so they are known to every inbox.
  static final _inUse = <String>{};

  Timer? _sweeper;
  final _offers = <String, _PendingOffer>{};
  final _transfers = <String, IncomingTransferWriter>{};

  Directory get _partials =>
      Directory(p.join(destination.path, '.ferrydrop-partial'));

  /// Clears what can no longer be continued, and starts watching for lost
  /// senders.
  Future<void> open() async {
    await _clearUnfinished(
      (folder) async =>
          (await UnfinishedTransfer.open(folder, _places)).id == null ||
          DateTime.now().difference(
                await UnfinishedTransfer.lastChange(folder),
              ) >
              _keepFor,
    );
    _sweeper = Timer.periodic(idleTimeout ~/ 4, (_) => _endIdleTransfers());
  }

  List<Directory> get _places => [destination, ?phoneStorage];

  /// Deletes the leftovers for which [shouldDelete] is true.
  Future<void> _clearUnfinished(
    Future<bool> Function(Directory folder) shouldDelete,
  ) async {
    if (!await _partials.exists()) return;
    await for (final entry in _partials.list(followLinks: false)) {
      if (_inUse.contains(entry.path)) continue;
      try {
        if (entry is! Directory || await shouldDelete(entry)) {
          await entry.delete(recursive: true);
        }
      } on FileSystemException {
        // From before the app was reinstalled. Android protects such files.
      }
    }
  }

  /// Withdraws every question and stops the running transfers.
  Future<void> close() async {
    if (_sweeper == null) return;
    _sweeper?.cancel();
    _sweeper = null;
    for (final offer in _offers.values.toList()) {
      withdraw(offer.withdrawn);
    }
    for (final transfer in _transfers.values.toList()) {
      await transfer.stop(TransferFailure.connectionLost);
    }
    _transfers.clear();
    try {
      await _partials.delete();
    } on FileSystemException {
      // Never created, or something in it can still be continued.
    }
  }

  void _endIdleTransfers() {
    final now = DateTime.now();
    _transfers.removeWhere((_, transfer) {
      // Remembering how a transfer ended for longer lets a sender that returns
      // late find out.
      final limit = transfer.isStopped ? idleTimeout * 2 : idleTimeout;
      if (now.difference(transfer.lastActivity) < limit) return false;
      unawaited(transfer.stop(TransferFailure.connectionLost));
      return true;
    });
  }

  /// Answers a request about transfer [id], where [rest] is the path after it.
  Future<Json> answer(
    HttpRequest request, {
    required String senderId,
    required String senderName,
    required String id,
    required List<String> rest,
  }) async {
    if (request.method == 'PUT' && rest.isEmpty) {
      await _receiveOffer(request, senderId, senderName, id);
      return {};
    }
    if (request.method == 'DELETE' && rest.isEmpty) {
      final offer = _offers[id];
      if (offer?.senderId == senderId) withdraw(offer!.withdrawn);
      final transfer = _transfers[id];
      if (transfer?.senderId == senderId) await transfer!.cancel();
      return {};
    }

    final transfer = _transfers[id];
    if (transfer == null || transfer.senderId != senderId) {
      throw TransferException(
        keepsUnfinished
            ? TransferFailure.unknownTransfer
            : TransferFailure.cancelled,
      );
    }
    switch ((request.method, rest)) {
      case ('GET', []):
        return {'files': await transfer.status()};
      case ('PUT', ['files', final fileIndex]):
        await _receiveData(request, transfer, _number(fileIndex));
        return {};
      case ('POST', ['files', final fileIndex, 'finish']):
        final message = await readSmallJson(request);
        await transfer.finish(_number(fileIndex), message.field('sha256'));
        return {};
      case ('POST', ['files', final fileIndex, 'skip']):
        await transfer.skip(_number(fileIndex));
        return {};
      default:
        throw const FormatException('Unknown request');
    }
  }

  static int _number(String text) {
    final value = RegExp(r'^\d+$').hasMatch(text) ? int.tryParse(text) : null;
    return value ?? (throw const FormatException('Expected a number'));
  }

  Future<void> _receiveData(
    HttpRequest request,
    IncomingTransferWriter transfer,
    int index,
  ) async {
    final offset = _number(request.uri.queryParameters['offset'] ?? '');
    final files = transfer.plan.files;
    // The server never passes on more than contentLength bytes, so a sender
    // cannot exceed the size that the user agreed to. A browser sends a file in
    // several requests, so less is fine.
    if (index >= files.length ||
        request.contentLength < 0 ||
        request.contentLength > files[index].size - offset) {
      throw const FormatException('Unexpected length');
    }
    try {
      await transfer.write(index, offset, liveBody(request));
    } on FileSystemException catch (error) {
      await transfer.stop(storageFailureOf(error));
      rethrow;
    }
  }

  Future<void> _receiveOffer(
    HttpRequest request,
    String senderId,
    String senderName,
    String id,
  ) async {
    fromHex(id, 16);
    final message = await readJson(liveBody(request), limit: maxOfferMessage);
    final plan = TransferPlan.fromJson(
      message.field('files'),
      isMove: message['move'] == true,
    );

    // A sender that lost the connection repeats its offer with the same ID.
    final running = _transfers[id];
    if (running != null) {
      if (running.senderId != senderId) {
        throw const TransferException(TransferFailure.busy);
      }
      switch (running.failure) {
        case null:
          return;
        case TransferFailure.cancelled:
          throw const TransferException(TransferFailure.cancelled);
        default:
          // The user of the other device tries again after a failure.
          _transfers.remove(id);
      }
    }
    var offer = _offers[id];
    if (offer == null) {
      if (_offers.values.any((offer) => offer.senderId == senderId)) {
        throw const TransferException(TransferFailure.busy);
      }
      offer = _PendingOffer(senderId, senderName);
      _offers[id] = offer;
      offer.accepted = _considerOffer(
        id,
        offer,
        plan,
      ).whenComplete(() => _offers.remove(id));
    } else if (offer.senderId != senderId) {
      throw const TransferException(TransferFailure.busy);
    }
    await offer.accepted;
  }

  Future<void> _considerOffer(
    String id,
    _PendingOffer offer,
    TransferPlan plan,
  ) async {
    final earlier = await _findEarlier(offer.senderId, plan);
    final received = earlier == null
        ? 0
        : await IncomingTransferWriter.countEarlierBytes(
            earlier,
            plan,
            destination,
            phoneStorage,
          );
    await _checkSpace(plan, received, earlier?.folder);
    // The same transfer, which the user has already accepted, continues without
    // asking again. That happens when this app was closed in the meantime.
    final accepted =
        earlier?.id == id ||
        await askUser(
          answerTimeout,
          offer.withdrawn,
          (withdrawn) => onOffer(
            IncomingOffer(
              senderName: offer.senderName,
              plan: plan,
              withdrawn: withdrawn,
              receivedBytes: received,
            ),
          ),
        );
    if (!accepted) throw const TransferException(TransferFailure.declined);
    // Other transfers may have used the space while the user was deciding.
    await _checkSpace(plan, received, earlier?.folder);
    if (_sweeper == null) {
      throw const TransferException(TransferFailure.connectionLost);
    }
    final folder = earlier?.folder ?? Directory(p.join(_partials.path, id));
    for (final other in _transfers.values.toList()) {
      // The sender started again before this device noticed that it had gone.
      if (other.partial.path == folder.path) {
        await other.stop(TransferFailure.cancelled);
      }
    }
    IncomingTransferWriter transfer;
    try {
      // Read again, because a transfer that was just stopped may have added to
      // it.
      transfer = await _start(id, offer, plan, folder, isKept: earlier != null);
    } on FileSystemException {
      if (earlier == null) rethrow;
      // Android does not let the app touch files from before it was
      // reinstalled, so use a new folder.
      transfer = await _start(
        id,
        offer,
        plan,
        Directory(p.join(_partials.path, id)),
        isKept: false,
      );
    }
    _transfers[id] = transfer;
    onTransfer(transfer);
  }

  Future<IncomingTransferWriter> _start(
    String id,
    _PendingOffer offer,
    TransferPlan plan,
    Directory folder, {
    required bool isKept,
  }) async {
    _inUse.add(folder.path);
    try {
      final transfer = await IncomingTransferWriter.open(
        id: id,
        senderId: offer.senderId,
        senderName: offer.senderName,
        plan: plan,
        destination: destination,
        phoneStorage: phoneStorage,
        partial: folder,
        record: isKept ? await UnfinishedTransfer.open(folder, _places) : null,
      );
      transfer.done.whenComplete(() => _inUse.remove(folder.path)).ignore();
      return transfer;
    } on Object {
      _inUse.remove(folder.path);
      rethrow;
    }
  }

  /// What is left of an earlier attempt to send [plan], or an empty record. Null
  /// if this transfer cannot be continued later.
  Future<UnfinishedTransfer?> _findEarlier(
    String senderId,
    TransferPlan plan,
  ) async {
    if (!keepsUnfinished) return null;
    final folder = Directory(
      p.join(_partials.path, UnfinishedTransfer.folderName(senderId, plan)),
    );
    // Someone can send the same files twice at once.
    final isTaken = _transfers.values.any(
      (transfer) =>
          transfer.partial.path == folder.path && transfer.isReceiving,
    );
    return isTaken ? null : UnfinishedTransfer.open(folder, _places);
  }

  /// Fails unless the rest of [plan] fits. Makes room, if necessary, by
  /// deleting unfinished transfers other than the one in [continued].
  Future<void> _checkSpace(
    TransferPlan plan,
    int received,
    Directory? continued,
  ) async {
    if (await _fits(plan.totalBytes - received)) return;
    await _clearUnfinished((folder) async => folder.path != continued?.path);
    if (await _fits(plan.totalBytes - received)) return;
    throw const TransferException(TransferFailure.storageFull);
  }

  Future<bool> _fits(int bytes) async {
    final free = await freeSpace?.call();
    if (free == null) return true;
    final promised = _transfers.values
        .where((transfer) => !transfer.isStopped)
        .fold(0, (sum, t) => sum + t.plan.totalBytes - t.receivedBytes);
    return bytes <= free - promised;
  }
}

class _PendingOffer {
  _PendingOffer(this.senderId, this.senderName);

  final String senderId;
  final String senderName;
  final withdrawn = Completer<void>();
  late final Future<void> accepted;
}
