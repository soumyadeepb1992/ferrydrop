import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'hex.dart';
import 'incoming_transfer.dart';
import 'protocol.dart';
import 'receiver_requests.dart';
import 'request_handling.dart';
import 'transfer_plan.dart';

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
  });

  final Directory destination;
  final Future<bool> Function(IncomingOffer offer) onOffer;
  final void Function(IncomingTransfer transfer) onTransfer;
  final Future<int?> Function()? freeSpace;
  final Duration answerTimeout;
  final Duration idleTimeout;

  /// How many inboxes are using each folder. An app can receive from another app
  /// and from a browser at the same time.
  static final _users = <String, int>{};

  Timer? _sweeper;
  final _offers = <String, _PendingOffer>{};
  final _transfers = <String, IncomingTransferWriter>{};

  Directory get _partials =>
      Directory(p.join(destination.path, '.ferrydrop-partial'));

  /// Clears anything left by a crash, and starts watching for lost senders.
  Future<void> open() async {
    final folder = _partials;
    final users = _users[folder.path] = (_users[folder.path] ?? 0) + 1;
    try {
      if (users == 1 && await folder.exists()) {
        await folder.delete(recursive: true);
      }
    } on FileSystemException {
      _release();
      rethrow;
    }
    _sweeper = Timer.periodic(idleTimeout ~/ 4, (_) => _endIdleTransfers());
  }

  void _release() => _users.update(_partials.path, (users) => users - 1);

  /// Withdraws every question and cancels unfinished transfers.
  Future<void> close() async {
    if (_sweeper == null) return;
    _sweeper?.cancel();
    _sweeper = null;
    for (final offer in _offers.values.toList()) {
      withdraw(offer.withdrawn);
    }
    for (final transfer in _transfers.values.toList()) {
      await transfer.cancel();
    }
    _transfers.clear();
    _release();
    try {
      await _partials.delete();
    } on FileSystemException {
      // Never created, or not empty. The next start clears it.
    }
  }

  void _endIdleTransfers() {
    final limit = DateTime.now().subtract(idleTimeout);
    _transfers.removeWhere((_, transfer) {
      if (transfer.lastActivity.isAfter(limit)) return false;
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
      throw const TransferException(TransferFailure.cancelled);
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
    final plan = TransferPlan.fromJson(message.field('files'));

    // A sender that lost the connection repeats its offer with the same ID.
    final running = _transfers[id];
    if (running != null) {
      if (running.senderId == senderId) return;
      throw const TransferException(TransferFailure.busy);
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
    await _checkSpace(plan);
    final accepted = await askUser(
      answerTimeout,
      offer.withdrawn,
      (withdrawn) => onOffer(
        IncomingOffer(
          senderName: offer.senderName,
          plan: plan,
          withdrawn: withdrawn,
        ),
      ),
    );
    if (!accepted) throw const TransferException(TransferFailure.declined);
    // Other transfers may have used the space while the user was deciding.
    await _checkSpace(plan);
    final transfer = IncomingTransferWriter(
      senderId: offer.senderId,
      senderName: offer.senderName,
      plan: plan,
      destination: destination,
      partial: Directory(p.join(_partials.path, id)),
    );
    _transfers[id] = transfer;
    onTransfer(transfer);
  }

  Future<void> _checkSpace(TransferPlan plan) async {
    final free = await freeSpace?.call();
    if (free == null) return;
    final promised = _transfers.values
        .where((transfer) => !transfer.isStopped)
        .fold(0, (sum, t) => sum + t.plan.totalBytes - t.receivedBytes);
    if (plan.totalBytes > free - promised) {
      throw const TransferException(TransferFailure.storageFull);
    }
  }
}

class _PendingOffer {
  _PendingOffer(this.senderId, this.senderName);

  final String senderId;
  final String senderName;
  final withdrawn = Completer<void>();
  late final Future<void> accepted;
}
