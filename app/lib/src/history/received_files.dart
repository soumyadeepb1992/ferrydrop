import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/device_platform.dart';
import '../platform/file_opener.dart';

/// Opens the only one of [paths], or lets the user choose. There are
/// [fileCount] files in all, which can be more than the known paths.
Future<void> openReceivedFiles(
  BuildContext context,
  DevicePlatform platform,
  List<String> paths, {
  required int fileCount,
}) async {
  if (paths case [final path]) {
    await _open(ScaffoldMessenger.of(context), platform, path);
  } else {
    await showDialog<void>(
      context: context,
      builder: (_) => _FilesDialog(paths, hidden: fileCount - paths.length),
    );
  }
}

String nameOf(String path) => Uri.file(path).pathSegments.last;

Future<void> _open(
  ScaffoldMessengerState messenger,
  DevicePlatform platform,
  String path,
) async {
  final result = await platform.openFile(File(path));
  final name = nameOf(path);
  final problem = switch (result) {
    OpenResult.opened => null,
    OpenResult.missing => '$name was moved or deleted',
    OpenResult.noApp => 'No app on this device can open $name',
    OpenResult.notAllowed =>
      '$name could be a program. If you trust the sender, open it from the '
          'FerryDrop folder in Downloads.',
  };
  if (problem == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(problem),
        persist: false,
        action: platform.canShowInFolder && result != OpenResult.missing
            ? SnackBarAction(
                label: 'Show in folder',
                onPressed: () => platform.showInFolder(File(path)),
              )
            : null,
      ),
    );
}

/// Shows in which folder [path] is.
Future<void> showReceivedFile(
  BuildContext context,
  DevicePlatform platform,
  String path,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final result = await platform.showInFolder(File(path));
  if (result == OpenResult.opened) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          result == OpenResult.missing
              ? '${nameOf(path)} was moved or deleted'
              : 'The folder could not be opened',
        ),
      ),
    );
}

class _FilesDialog extends ConsumerWidget {
  const _FilesDialog(this.paths, {required this.hidden});

  final List<String> paths;

  /// How many more files there are.
  final int hidden;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(devicePlatformProvider);
    // Messages would otherwise appear behind the dialog.
    return ScaffoldMessenger(
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: Colors.transparent,
          body: AlertDialog(
            title: const Text('Open a file'),
            contentPadding: const EdgeInsets.symmetric(vertical: 16),
            content: SizedBox(
              width: 420,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final path in paths)
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 24,
                      ),
                      title: Text(
                        nameOf(path),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: platform.canShowInFolder
                          ? IconButton(
                              onPressed: () =>
                                  showReceivedFile(context, platform, path),
                              tooltip: 'Show ${nameOf(path)} in its folder',
                              icon: const Icon(Icons.folder_open),
                            )
                          : null,
                      onTap: () =>
                          _open(ScaffoldMessenger.of(context), platform, path),
                    ),
                  if (hidden > 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                      child: Text(
                        'The other $hidden are in Downloads, under FerryDrop.',
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
