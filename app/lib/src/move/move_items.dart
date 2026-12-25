import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/device_platform.dart';

/// What the user chose to move to a new phone.
final moveItemsProvider =
    NotifierProvider<MoveItemsNotifier, Map<MoveItem, ChosenItem>>(
      MoveItemsNotifier.new,
    );

/// The things on a phone that can move.
enum MoveItem {
  camera('Camera photos and videos', Icons.photo_camera_outlined, 'DCIM'),
  pictures('Pictures and screenshots', Icons.image_outlined, 'Pictures'),
  movies('Movies', Icons.movie_outlined, 'Movies'),
  music('Music', Icons.music_note_outlined, 'Music'),
  documents('Documents', Icons.description_outlined, 'Documents'),
  whatsApp(
    'WhatsApp photos and files',
    Icons.chat_outlined,
    'Android/media/com.whatsapp/WhatsApp/Media',
  ),
  downloads('Files from Downloads', Icons.download_outlined, null),
  otherFolder('Another folder', Icons.folder_outlined, ''),
  contacts('Contacts', Icons.contacts_outlined, null);

  const MoveItem(this.label, this.icon, this.folder);

  final String label;
  final IconData icon;

  /// The folder that Android shows first, or null if it is not a folder.
  final String? folder;
}

sealed class ChosenItem {
  const ChosenItem();
}

class ItemLoading extends ChosenItem {
  const ItemLoading();
}

class ItemProblem extends ChosenItem {
  const ItemProblem(this.explanation);

  final String explanation;
}

class ItemReady extends ChosenItem {
  ItemReady(this.files, {this.folder, this.contacts});

  /// With their paths on this phone.
  final List<SendableFile> files;

  /// The folder that the user chose, if it was a folder.
  final String? folder;

  /// How many contacts there are, if these are contacts.
  final int? contacts;

  late final int totalBytes = files.fold(0, (sum, file) => sum + file.size);
}

class MoveItemsNotifier extends Notifier<Map<MoveItem, ChosenItem>> {
  @override
  Map<MoveItem, ChosenItem> build() => const {};

  void remove(MoveItem item) => state = {...state}..remove(item);

  /// Lets the user choose the files of [item], then counts them.
  Future<void> choose(MoveItem item) async {
    final before = state[item];
    if (before is ItemLoading) return;
    _set(item, const ItemLoading());
    final platform = ref.read(devicePlatformProvider);
    try {
      final chosen = switch (item) {
        MoveItem.contacts => await platform.exportContacts(),
        MoveItem.downloads => await _pickDownloads(platform),
        _ => await platform.pickFolder(item.folder!),
      };
      _set(item, switch (chosen) {
        null => before,
        ItemReady(files: []) => ItemProblem(
          item == MoveItem.contacts
              ? 'There are no contacts on this phone'
              : 'There are no files in this folder',
        ),
        _ => chosen,
      });
    } on PlatformException catch (error) {
      _set(
        item,
        ItemProblem(switch (error.code) {
          'denied' =>
            'Allow FerryDrop to read your contacts in the system settings, '
                'then try again',
          'elsewhere' => 'Choose a folder that is stored on this phone',
          _ => 'This could not be read',
        }),
      );
    }
  }

  static Future<ItemReady?> _pickDownloads(DevicePlatform platform) async {
    final files = await platform.pickFiles();
    if (files.isEmpty) return null;
    return ItemReady([
      for (final file in files)
        SendableFile(
          path: 'Download/${file.path}',
          size: file.size,
          modified: file.modified,
          open: file.open,
        ),
    ]);
  }

  void _set(MoveItem item, ChosenItem? chosen) {
    if (!ref.mounted) return;
    state = chosen == null
        ? ({...state}..remove(item))
        : {...state, item: chosen};
  }
}

/// Everything in [items], once, with its path on the new phone.
List<SendableFile> filesToMove(Iterable<ChosenItem> items) {
  // Folders that the user chose can be inside each other.
  final byPath = {
    for (final item in items.whereType<ItemReady>())
      for (final file in item.files) file.path: (item, file),
  };
  return [
    for (final (item, file) in byPath.values)
      SendableFile(
        path: item.contacts == null ? pathOnNewPhone(file.path) : file.path,
        size: file.size,
        modified: file.modified,
        open: file.open,
      ),
  ];
}
