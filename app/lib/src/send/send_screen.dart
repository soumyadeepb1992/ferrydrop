import 'package:material_ui/material_ui.dart';

import '../common/empty_state.dart';

class SendScreen extends StatelessWidget {
  const SendScreen({super.key});

  @override
  Widget build(BuildContext context) => const EmptyState(
    icon: Icons.upload,
    title: 'Sending is not ready yet',
    message:
        'This early version is for checking that FerryDrop installs and opens.',
  );
}
