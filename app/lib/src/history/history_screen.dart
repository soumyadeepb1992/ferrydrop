import 'package:material_ui/material_ui.dart';

import '../common/empty_state.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) => const EmptyState(
    icon: Icons.history,
    title: 'No transfers yet',
    message:
        'Files you send and receive will be listed here, on this device only.',
  );
}
