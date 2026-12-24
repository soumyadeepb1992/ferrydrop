import 'dart:async';
import 'dart:isolate';

/// Another isolate, which runs functions sent from this one and keeps objects
/// that they create.
///
/// Dart copies everything a function refers to, including variables that other
/// functions in the same block refer to. So create such functions in small
/// static functions, where nothing unexpected can come along.
class Worker {
  Worker._(this._commands);

  final SendPort _commands;

  /// Starts an isolate, which ends with this one. It runs [setUp] first.
  static Future<Worker> start([void Function()? setUp]) async {
    final ready = ReceivePort();
    await Isolate.spawn(_main, (ready.sendPort, Isolate.current, setUp));
    return Worker._(await ready.first as SendPort);
  }

  static void _main((SendPort, Isolate, void Function()?) start) {
    final (ready, parent, setUp) = start;
    final parentExit = RawReceivePort((_) => Isolate.exit());
    parent.addOnExitListener(parentExit.sendPort);
    setUp?.call();
    final commands = ReceivePort()..listen(_execute);
    ready.send(commands.sendPort);
  }

  static Future<void> _execute(Object? command) async {
    final (task, reply) = command! as (FutureOr<Object?> Function(), SendPort);
    await _reply(reply, task);
  }

  /// Runs [task] in the other isolate and returns its result, which is copied.
  Future<R> run<R>(FutureOr<R> Function() task) => _request(_commands, task);
}

/// A function that the other isolate can call, although it runs in this one.
class HostFunction<A, R> {
  HostFunction(FutureOr<R> Function(A argument) function) {
    // Ports call back outside any zone, and errors cannot cross between zones.
    _port = RawReceivePort(
      Zone.current.bindUnaryCallbackGuarded((Object? message) {
        final (argument, reply) = message! as (A, SendPort);
        unawaited(_reply(reply, () => function(argument)));
      }),
    );
  }

  late final RawReceivePort _port;

  /// What the other isolate calls. Unlike this object, it can be sent there.
  late final remote = RemoteFunction<A, R>._(_port.sendPort);

  /// Later calls are never answered.
  void close() => _port.close();
}

class RemoteFunction<A, R> {
  const RemoteFunction._(this._port);

  final SendPort _port;

  Future<R> call(A argument) => _request(_port, argument);
}

Future<R> _request<R>(SendPort port, Object? argument) {
  final result = Completer<R>();
  late final RawReceivePort answers;
  answers = RawReceivePort((Object? message) {
    answers.close();
    switch (message) {
      case (:final Object error, :final StackTrace stack):
        result.completeError(error, stack);
      case (value: final value):
        result.complete(value as R);
    }
  });
  try {
    port.send((argument, answers.sendPort));
  } on Object {
    answers.close();
    rethrow;
  }
  return result.future;
}

Future<void> _reply(SendPort port, FutureOr<Object?> Function() task) async {
  try {
    port.send((value: await task()));
  } on Object catch (error, stack) {
    try {
      port.send((error: error, stack: stack));
    } on ArgumentError {
      // Some errors hold things that cannot be sent.
      port.send((error: Exception('$error'), stack: stack));
    }
  }
}

/// Objects that live in the current isolate and are known elsewhere by number.
class Registry<T extends Object> {
  final _objects = <int, T>{};
  int _next = 0;

  int add(T object) {
    _objects[_next] = object;
    return _next++;
  }

  T? operator [](int id) => _objects[id];

  T? remove(int id) => _objects.remove(id);
}
