import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../common/format.dart';
import 'questions.dart';

/// Shows [question] until it is answered or withdrawn.
Future<void> showQuestion(BuildContext context, Question question) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(canPop: false, child: _QuestionDialog(question)),
    );

class _QuestionDialog extends ConsumerWidget {
  const _QuestionDialog(this.question);

  final Question question;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(questionProvider, (_, current) {
      if (current == question) return;
      final navigator = Navigator.of(context);
      final route = ModalRoute.of(context)!;
      // Another dialog can be on top of this one.
      route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
    });
    void answer({required bool accept}) =>
        ref.read(questionProvider.notifier).answer(question, accept: accept);

    return switch (question) {
      OfferQuestion(:final offer) => AlertDialog(
        scrollable: true,
        title: Text(
          offer.plan.isMove
              ? 'Move everything to this phone?'
              : 'Accept ${formatFileCount(offer.plan.files.length)}?',
        ),
        content: _OfferDetails(offer),
        actions: [
          TextButton(
            onPressed: () => answer(accept: false),
            child: const Text('Decline'),
          ),
          FilledButton(
            onPressed: () => answer(accept: true),
            child: const Text('Accept'),
          ),
        ],
      ),
      PairingQuestion(:final request) => AlertDialog(
        scrollable: true,
        title: Text('Pair with ${request.deviceName}?'),
        content: PairingCode(
          request.code,
          explanation:
              'Accept only if you expect this and the other device shows the '
              'same code. You do this once for each device.',
        ),
        actions: [
          TextButton(
            onPressed: () => answer(accept: false),
            child: const Text('Decline'),
          ),
          FilledButton(
            onPressed: () => answer(accept: true),
            child: const Text('Codes match'),
          ),
        ],
      ),
    };
  }
}

/// Six digits to compare with another device.
class PairingCode extends StatelessWidget {
  const PairingCode(this.code, {required this.explanation, super.key});

  final String code;
  final String explanation;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        '${code.substring(0, 3)} ${code.substring(3)}',
        semanticsLabel: code.split('').join(' '),
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.displaySmall
            ?.copyWith(letterSpacing: 4),
      ),
      const SizedBox(height: 16),
      Text(explanation),
    ],
  );
}

class _OfferDetails extends StatelessWidget {
  const _OfferDetails(this.offer);

  final IncomingOffer offer;

  static const _shownFiles = 5;

  @override
  Widget build(BuildContext context) {
    final files = offer.plan.files;
    final hidden = files.length - _shownFiles;
    if (offer.plan.isMove) {
      return Text(
        '${offer.senderName} sends ${formatFileCount(files.length)}, '
        '${formatSize(offer.plan.totalBytes)} in all. They go into the same '
        'folders as there, and nothing on this phone is replaced.'
        '${offer.receivedBytes > 0 ? ' ${formatSize(offer.receivedBytes)} is '
                  'already here and is not copied again.' : ''}',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${offer.senderName} wants to send '
          '${formatSize(offer.plan.totalBytes)}.',
        ),
        if (offer.receivedBytes > 0) ...[
          const SizedBox(height: 4),
          Text(
            '${formatSize(offer.receivedBytes)} is already here from an earlier '
            'attempt, so this continues where it stopped.',
          ),
        ],
        const SizedBox(height: 12),
        for (final file in files.take(_shownFiles))
          Text(
            '• ${file.path.join('/')} (${formatSize(file.size)})',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        if (hidden > 0) Text('and ${formatFileCount(hidden)} more'),
      ],
    );
  }
}
