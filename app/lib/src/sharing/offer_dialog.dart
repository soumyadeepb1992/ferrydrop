import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../common/format.dart';
import 'browser_session.dart';

/// The offer that is waiting for an answer, if any.
final pendingOfferProvider = Provider<IncomingOffer?>(
  (ref) => switch (ref.watch(browserSessionProvider)) {
    SessionOn(:final offer) => offer,
    _ => null,
  },
);

/// Asks whether to accept [offer]. Closes by itself if the sender gives up.
class OfferDialog extends ConsumerWidget {
  const OfferDialog({required this.offer, super.key});

  final IncomingOffer offer;

  static const _shownFiles = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(pendingOfferProvider, (_, current) {
      if (current != offer) Navigator.of(context).pop();
    });
    void answer({required bool accept}) =>
        ref.read(browserSessionProvider.notifier).answerOffer(accept: accept);

    final files = offer.plan.files;
    final hidden = files.length - _shownFiles;
    return AlertDialog(
      scrollable: true,
      title: Text('Accept ${formatFileCount(files.length)}?'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${offer.senderName} wants to send '
            '${formatSize(offer.plan.totalBytes)}.',
          ),
          const SizedBox(height: 12),
          for (final file in files.take(_shownFiles))
            Text(
              '• ${file.path.join('/')} (${formatSize(file.size)})',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          if (hidden > 0) Text('and ${formatFileCount(hidden)} more'),
        ],
      ),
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
    );
  }
}
