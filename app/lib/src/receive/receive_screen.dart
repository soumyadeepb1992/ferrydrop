import 'package:material_ui/material_ui.dart';

import '../common/empty_state.dart';

class ReceiveScreen extends StatelessWidget {
  const ReceiveScreen({super.key});

  @override
  Widget build(BuildContext context) => const EmptyState(
    icon: Icons.download,
    title: 'Receiving is not ready yet',
    message:
        'This early version is for checking that FerryDrop installs and opens.',
  );
}
