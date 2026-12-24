import 'dart:async';
import 'dart:io';

import 'protocol.dart';

/// Whether something on this device listens on [port].
Future<bool> acceptsConnections(int port) async {
  try {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      timeout: const Duration(seconds: 2),
    );
    socket.destroy();
    return true;
  } on SocketException {
    return false;
  }
}

/// Runs [handler] and sends its answer, or the reason why it failed.
///
/// Never throws, because a hostile request must not be able to stop the app.
Future<void> answerRequest(
  HttpRequest request,
  Future<(int, Json)?> Function(HttpRequest request) handler,
) async {
  try {
    // Null means that the handler has already answered.
    if (await handler(request) case (final status, final body)) {
      await request.response.sendJson(body, status: status);
    }
  } catch (error) {
    // The connection itself may be what failed.
    request.response.done.ignore();
    try {
      if (_isUpload(request)) {
        // The sender does not look for an answer until it has sent everything,
        // which could be gigabytes. Hanging up stops it at once, and it then
        // asks for the status to learn what went wrong.
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.destroy();
      } else {
        await _sendError(request.response, error);
      }
    } catch (_) {
      // The connection is already gone, so there is nobody left to tell.
    }
  }
}

bool _isUpload(HttpRequest request) =>
    request.method == 'PUT' && request.uri.path.contains('/files/');

Future<void> _sendError(HttpResponse response, Object error) {
  final (status, failure) = switch (error) {
    TransferException(:final failure) => (_statusOf(failure), failure),
    FormatException() => (HttpStatus.badRequest, TransferFailure.incompatible),
    FileSystemException() => (
      HttpStatus.insufficientStorage,
      storageFailureOf(error),
    ),
    _ => (HttpStatus.badRequest, TransferFailure.connectionLost),
  };
  return response.sendJson({'error': failure.code}, status: status);
}

int _statusOf(TransferFailure failure) => switch (failure) {
  TransferFailure.declined => HttpStatus.forbidden,
  TransferFailure.notPaired => HttpStatus.unauthorized,
  TransferFailure.outOfStep => HttpStatus.conflict,
  TransferFailure.cancelled => HttpStatus.gone,
  TransferFailure.busy => HttpStatus.tooManyRequests,
  TransferFailure.storageFull => HttpStatus.insufficientStorage,
  TransferFailure.corrupted => HttpStatus.unprocessableEntity,
  _ => HttpStatus.badRequest,
};

TransferFailure storageFailureOf(FileSystemException error) {
  final code = error.osError?.errorCode;
  final isFull = Platform.isWindows ? code == 39 || code == 112 : code == 28;
  return isFull ? TransferFailure.storageFull : TransferFailure.storageFailed;
}

/// The body of [request], giving up on a sender that has stopped sending
/// without disconnecting.
Stream<List<int>> liveBody(HttpRequest request) => request.timeout(
  const Duration(seconds: 30),
  onTimeout: (sink) => sink
    ..addError(const TransferException(TransferFailure.connectionLost))
    ..close(),
);

Future<Json> readSmallJson(HttpRequest request) =>
    readJson(liveBody(request), limit: maxSmallMessage);

/// Asks the user a question, treating silence or withdrawal as a no.
Future<bool> askUser(
  Duration timeout,
  Completer<void> withdrawn,
  Future<bool> Function(Future<void> withdrawn) question,
) async {
  final answer = await Future.any([
    question(withdrawn.future),
    withdrawn.future.then((_) => false),
  ]).timeout(timeout, onTimeout: () => false);
  withdraw(withdrawn);
  return answer;
}

void withdraw(Completer<void>? question) {
  if (question != null && !question.isCompleted) question.complete();
}
