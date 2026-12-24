import 'package:material_ui/material_ui.dart';

import '../common/empty_state.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) => const EmptyState(
    icon: Icons.history,
    title: 'History is not ready yet',
    message:
        'A later version will list the files you send and receive, on this '
        'device only.',
  );
}
