import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../nearby/identity.dart';
import 'device_name_provider.dart';
import 'privacy_policy_screen.dart';
import 'theme_mode_provider.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _DeviceNameTile(),
        const SizedBox(height: 24),
        Text('Theme', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(value: ThemeMode.system, label: Text('System')),
              ButtonSegment(value: ThemeMode.light, label: Text('Light')),
              ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
            ],
            selected: {ref.watch(themeModeProvider)},
            onSelectionChanged: (selection) =>
                ref.read(themeModeProvider.notifier).select(selection.single),
          ),
        ),
        const SizedBox(height: 24),
        const _PairedDevices(),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Image.asset(
            'assets/logo/ferrydrop.png',
            width: 48,
            height: 48,
            excludeFromSemantics: true,
          ),
          title: const Text('FerryDrop'),
          subtitle: const Text('No account, ads, tracking or cloud server.'),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Privacy policy'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const PrivacyPolicyScreen(),
            ),
          ),
        ),
      ],
    );
  }
}

class _PairedDevices extends ConsumerWidget {
  const _PairedDevices();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(pairedDevicesProvider).value ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Paired devices', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          devices.isEmpty
              ? 'None yet. You pair the first time you send to a device.'
              : 'These can offer you files and send you texts.',
        ),
        for (final device in devices)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.devices),
            title: Text(device.name),
            trailing: TextButton(
              onPressed: () => ref
                  .read(pairedDevicesProvider.notifier)
                  .remove(device.fingerprint),
              child: Text('Forget', semanticsLabel: 'Forget ${device.name}'),
            ),
          ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _DeviceNameTile extends ConsumerWidget {
  const _DeviceNameTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(deviceNameProvider).value;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Device name'),
      subtitle: Text(
        name == null
            ? ''
            : '$name\nOther people see this name. It is stored only here.',
      ),
      trailing: const Icon(Icons.edit_outlined),
      onTap: name == null
          ? null
          : () => showDialog<void>(
              context: context,
              builder: (_) => _DeviceNameDialog(name),
            ),
    );
  }
}

class _DeviceNameDialog extends ConsumerStatefulWidget {
  const _DeviceNameDialog(this.name);

  final String name;

  @override
  ConsumerState<_DeviceNameDialog> createState() => _DeviceNameDialogState();
}

class _DeviceNameDialogState extends ConsumerState<_DeviceNameDialog> {
  late final _controller = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    ref.read(deviceNameProvider.notifier).rename(_controller.text);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Device name'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: 40,
      textCapitalization: TextCapitalization.words,
      decoration: const InputDecoration(
        hintText: 'My phone',
        helperText: 'Leave empty to use the name from the system.',
        helperMaxLines: 2,
      ),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}
