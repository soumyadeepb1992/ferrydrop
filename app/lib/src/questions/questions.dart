import 'dart:async';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The question from another device that is on the screen, if any.
final questionProvider = NotifierProvider<QuestionsNotifier, Question?>(
  QuestionsNotifier.new,
);

sealed class Question {
  Question(this._withdrawn);

  /// Completes if the other device gives up.
  final Future<void> _withdrawn;
  final _answer = Completer<bool>();
}

class OfferQuestion extends Question {
  OfferQuestion(this.offer) : super(offer.withdrawn);

  final IncomingOffer offer;
}

class PairingQuestion extends Question {
  PairingQuestion(this.request) : super(request.withdrawn);

  final PairingRequest request;
}

class QuestionsNotifier extends Notifier<Question?> {
  /// Two devices can ask at once. The gap stops a double tap on one question
  /// from also answering the next.
  static const _gap = Duration(milliseconds: 600);

  final _waiting = <Question>[];
  Timer? _next;

  @override
  Question? build() {
    ref.onDispose(() => _next?.cancel());
    return null;
  }

  Future<bool> ask(Question question) {
    unawaited(question._withdrawn.then((_) => _finish(question, false)));
    if (state == null && _next == null) {
      state = question;
    } else {
      _waiting.add(question);
    }
    return question._answer.future;
  }

  void answer(Question question, {required bool accept}) =>
      _finish(question, accept);

  void _finish(Question question, bool answer) {
    if (question._answer.isCompleted) return;
    question._answer.complete(answer);
    _waiting.remove(question);
    if (!ref.mounted || state != question) return;
    state = null;
    _next = Timer(_gap, () {
      _next = null;
      if (_waiting.isNotEmpty) state = _waiting.removeAt(0);
    });
  }
}
