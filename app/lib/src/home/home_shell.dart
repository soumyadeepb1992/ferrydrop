import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../history/history_screen.dart';
import '../nearby/app_receiver.dart';
import '../platform/device_platform.dart';
import '../questions/question_dialog.dart';
import '../questions/questions.dart';
import '../receive/receive_screen.dart';
import '../send/send_screen.dart';
import '../settings/settings_screen.dart';
import '../sharing/browser_session.dart';
import '../texts/received_texts.dart';
import '../transfers/transfers.dart';

typedef _Destination = ({
  String label,
  IconData icon,
  IconData selectedIcon,
  Widget screen,
});

const List<_Destination> _destinations = [
  (
    label: 'Send',
    icon: Icons.upload_outlined,
    selectedIcon: Icons.upload,
    screen: SendScreen(),
  ),
  (
    label: 'Receive',
    icon: Icons.download_outlined,
    selectedIcon: Icons.download,
    screen: ReceiveScreen(),
  ),
  (
    label: 'History',
    icon: Icons.history_outlined,
    selectedIcon: Icons.history,
    screen: HistoryScreen(),
  ),
  (
    label: 'Settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
    screen: SettingsScreen(),
  ),
];

/// Shows the four main screens, with a bottom bar on phones and a side rail
/// on wider windows.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  static const _railBreakpoint = 600.0;
  static const _receiveIndex = 1;

  int _selected = 0;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _onResume() {
    if (!ref.read(devicePlatformProvider).mustStayOnScreen) return;
    unawaited(ref.read(appReceiverProvider.notifier).checkAfterBackground());
    unawaited(ref.read(browserSessionProvider.notifier).checkAfterBackground());
  }

  void _select(int index) => setState(() => _selected = index);

  @override
  Widget build(BuildContext context) {
    // Here rather than on one screen, so that these work whichever screen is
    // open.
    ref
      ..listen(appReceiverProvider, (_, _) {})
      ..listen(questionProvider, (_, question) {
        if (question != null) showQuestion(context, question);
      })
      ..listen(transfersProvider, (before, now) {
        final isNew = now.length > (before?.length ?? 0);
        if (isNew && now.first.isIncoming) _select(_receiveIndex);
      })
      ..listen(receivedTextsProvider, (before, now) {
        final isNew = now.isNotEmpty && !(before ?? const []).contains(now[0]);
        if (!isNew || _selected == _receiveIndex) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${now.first.senderName} sent you a text'),
            persist: false,
            action: SnackBarAction(
              label: 'Show',
              onPressed: () => _select(_receiveIndex),
            ),
          ),
        );
      });
    final isWide = MediaQuery.sizeOf(context).width >= _railBreakpoint;
    final screen = SafeArea(child: _destinations[_selected].screen);

    return Scaffold(
      appBar: AppBar(title: Text(_destinations[_selected].label)),
      body: isWide
          ? Row(
              children: [
                NavigationRail(
                  selectedIndex: _selected,
                  onDestinationSelected: _select,
                  labelType: NavigationRailLabelType.all,
                  destinations: [
                    for (final d in _destinations)
                      NavigationRailDestination(
                        icon: Icon(d.icon),
                        selectedIcon: Icon(d.selectedIcon),
                        label: Text(d.label),
                      ),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: screen),
              ],
            )
          : screen,
      bottomNavigationBar: isWide
          ? null
          : NavigationBar(
              selectedIndex: _selected,
              onDestinationSelected: _select,
              destinations: [
                for (final d in _destinations)
                  NavigationDestination(
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selectedIcon),
                    label: d.label,
                  ),
              ],
            ),
    );
  }
}
