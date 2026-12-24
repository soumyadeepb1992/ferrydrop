import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Texts and links from other devices since the app opened, newest first.
final receivedTextsProvider =
    NotifierProvider<ReceivedTextsNotifier, List<ReceivedText>>(
      ReceivedTextsNotifier.new,
    );

class ReceivedText {
  const ReceivedText(this.senderName, this.text);

  final String senderName;
  final String text;
}

class ReceivedTextsNotifier extends Notifier<List<ReceivedText>> {
  /// Stops another device from filling the memory.
  static const _limit = 50;

  @override
  List<ReceivedText> build() => const [];

  void add(String senderName, String text) =>
      state = [ReceivedText(senderName, text), ...state.take(_limit - 1)];

  void remove(ReceivedText text) => state = [
    for (final other in state)
      if (other != text) other,
  ];
}

/// Shows the received texts. Takes no space if there are none.
class ReceivedTextCards extends ConsumerWidget {
  const ReceivedTextCards({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final received in ref.watch(receivedTextsProvider))
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'From ${received.senderName}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                // Plain text, never a link to tap, because another device
                // chose what it says.
                SelectableText(received.text, maxLines: 6, minLines: 1),
                Wrap(
                  children: [
                    TextButton.icon(
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        await Clipboard.setData(
                          ClipboardData(text: received.text),
                        );
                        messenger.showSnackBar(
                          const SnackBar(content: Text('Copied')),
                        );
                      },
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy'),
                    ),
                    TextButton.icon(
                      onPressed: () => ref
                          .read(receivedTextsProvider.notifier)
                          .remove(received),
                      icon: const Icon(Icons.close),
                      label: const Text('Remove'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
    ],
  );
}
