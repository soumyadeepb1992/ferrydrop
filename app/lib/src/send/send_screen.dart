import 'package:material_ui/material_ui.dart';

import '../sharing/browser_session_view.dart';

class SendScreen extends StatelessWidget {
  const SendScreen({super.key});

  @override
  Widget build(BuildContext context) => BrowserSessionView(
    icon: Icons.upload,
    title: 'Send files to any device',
    message:
        'Choose files, then open them on the other phone or laptop in its '
        'browser. It does not need FerryDrop.',
    actionLabel: 'Choose files',
    onStart: (session) => session.shareFiles(),
  );
}
