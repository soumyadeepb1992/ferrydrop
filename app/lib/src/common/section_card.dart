import 'package:material_ui/material_ui.dart';

/// Cards in one column, which stays narrow in a wide window.
class CardList extends StatelessWidget {
  const CardList({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: ListView(padding: const EdgeInsets.all(16), children: children),
    ),
  );
}

/// A card with a title, and optionally a message, rows and buttons.
class SectionCard extends StatelessWidget {
  const SectionCard({
    required this.title,
    this.message,
    this.problem,
    this.children = const [],
    this.actions = const [],
    super.key,
  });

  final String title;
  final String? message;

  /// What went wrong, if anything.
  final String? problem;
  final List<Widget> children;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                if (message case final message?) ...[
                  const SizedBox(height: 4),
                  Text(message),
                ],
                if (problem case final problem?) ...[
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      problem,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ],
              ],
            ),
          ),
          ...children,
          if (actions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Wrap(spacing: 8, children: actions),
            ),
        ],
      ),
    );
  }
}
