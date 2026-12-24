import 'package:material_ui/material_ui.dart';

import '../sharing/browser_session_view.dart';

class ReceiveScreen extends StatelessWidget {
  const ReceiveScreen({super.key});

  @override
  Widget build(BuildContext context) => BrowserSessionView(
    icon: Icons.download,
    title: 'Receive files from any device',
    message:
        'The other phone or laptop sends them from its browser. It does not '
        'need FerryDrop.',
    actionLabel: 'Start receiving',
    onStart: (session) => session.start(),
  );
}
