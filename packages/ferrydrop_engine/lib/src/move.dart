/// Where the files of a move to a new phone go.
library;

import 'transfer_plan.dart';

/// The folders that every Android phone has and where apps can save files.
const _sharedFolders = {
  'DCIM',
  'Pictures',
  'Movies',
  'Music',
  'Podcasts',
  'Audiobooks',
  'Recordings',
  'Documents',
  'Download',
};

const _pictures = {
  'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'avif', 'bmp', 'dng',
  'mp4', 'm4v', 'mov', 'mkv', 'webm', '3gp', 'avi', //
};
const _sounds = {
  'mp3', 'm4a', 'aac', 'wav', 'flac', 'ogg', 'opus', 'amr', //
};

/// Where a file at [path] on the old phone belongs on the new one.
///
/// Android lets apps save only in the shared folders. Files from another app's
/// folder, such as `Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Images`,
/// go to a folder with the same name in Pictures, Music or Documents.
String pathOnNewPhone(String path) {
  final parts = path.split('/');
  if (_sharedFolders.contains(parts.first) && parts.length > 1) return path;
  var rest = parts;
  if (parts case ['Android', 'media', _, ...final own] when own.isNotEmpty) {
    final media = own.indexOf('Media');
    rest = media >= 0 && media < own.length - 1 ? own.sublist(media + 1) : own;
  }
  final extension = parts.last.split('.').last.toLowerCase();
  final folder = _pictures.contains(extension)
      ? 'Pictures'
      : _sounds.contains(extension)
      ? 'Music'
      : 'Documents';
  return [folder, ...rest].join('/');
}

/// Whether the receiver may put [file] back where the sender says. Hidden files
/// can change how a folder works. For example, `.nomedia` hides its photos.
bool canPutBack(OfferedFile file) =>
    file.path.length > 1 &&
    _sharedFolders.contains(file.path.first) &&
    !file.path.any((part) => part.startsWith('.'));
