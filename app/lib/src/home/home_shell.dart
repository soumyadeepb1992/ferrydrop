import 'package:material_ui/material_ui.dart';

import '../history/history_screen.dart';
import '../receive/receive_screen.dart';
import '../send/send_screen.dart';
import '../settings/settings_screen.dart';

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
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  static const _railBreakpoint = 600.0;

  int _selected = 0;

  void _select(int index) => setState(() => _selected = index);

  @override
  Widget build(BuildContext context) {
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
