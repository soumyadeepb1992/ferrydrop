import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

enum OpenResult {
  opened,

  /// The file was moved or deleted.
  missing,

  /// No app here can open it.
  noApp,

  /// It could be a program, which FerryDrop never starts.
  notAllowed,
}

/// The kinds of files that a computer may open directly. Another device chose
/// the file, and opening a program or a script would run it.
const _harmless = {
  // Pictures
  'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'avif', 'bmp', 'tif',
  'tiff', 'dng',
  // Sound and video
  'mp3', 'm4a', 'aac', 'wav', 'flac', 'ogg', 'opus', 'mp4', 'm4v', 'mov',
  'mkv', 'webm', 'avi', '3gp',
  // Documents, without the kinds that hold macros
  'pdf', 'txt', 'md', 'csv', 'rtf', 'docx', 'xlsx', 'pptx', 'odt', 'ods',
  'odp', 'epub',
};

bool isHarmless(String path) =>
    _harmless.contains(path.split('.').last.toLowerCase());

/// Opens files and folders on a computer.
class FileOpener {
  const FileOpener();

  static const _mac = MethodChannel('ferrydrop/files');

  Future<OpenResult> open(File file) async {
    if (!await file.exists()) return OpenResult.missing;
    if (!isHarmless(file.path)) return OpenResult.notAllowed;
    final bool isOpen;
    if (Platform.isWindows) {
      isOpen = _shellExecute(file.path);
    } else if (Platform.isMacOS) {
      isOpen = await _mac.invokeMethod<bool>('open', file.path) ?? false;
    } else {
      isOpen = await _run('xdg-open', [file.path]);
    }
    return isOpen ? OpenResult.opened : OpenResult.noApp;
  }

  /// Opens the folder that holds [file] and, where the system can, selects it.
  Future<OpenResult> showInFolder(File file) async {
    if (!await file.exists()) return OpenResult.missing;
    final bool isOpen;
    if (Platform.isWindows) {
      // Windows does not allow quotation marks in names.
      isOpen = _shellExecute(
        'explorer.exe',
        '/select,"${file.absolute.path.replaceAll('/', r'\')}"',
      );
    } else if (Platform.isMacOS) {
      isOpen = await _mac.invokeMethod<bool>('show', file.path) ?? false;
    } else {
      isOpen = await _run('xdg-open', [file.parent.path]);
    }
    return isOpen ? OpenResult.opened : OpenResult.noApp;
  }

  static Future<bool> _run(String program, List<String> arguments) async {
    try {
      return (await Process.run(program, arguments)).exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  /// Called directly, because a command line or a web address would give some
  /// characters in the name a special meaning.
  static bool _shellExecute(String file, [String? parameters]) =>
      using((arena) {
        final execute = DynamicLibrary.open('shell32.dll')
            .lookupFunction<
              IntPtr Function(
                IntPtr window,
                Pointer<Utf16> verb,
                Pointer<Utf16> file,
                Pointer<Utf16> parameters,
                Pointer<Utf16> folder,
                Int32 show,
              ),
              int Function(
                int window,
                Pointer<Utf16> verb,
                Pointer<Utf16> file,
                Pointer<Utf16> parameters,
                Pointer<Utf16> folder,
                int show,
              )
            >('ShellExecuteW');
        const showNormal = 1;
        final result = execute(
          0,
          'open'.toNativeUtf16(allocator: arena),
          // Mixed slashes confuse some programs.
          file.replaceAll('/', r'\').toNativeUtf16(allocator: arena),
          parameters?.toNativeUtf16(allocator: arena) ?? nullptr,
          nullptr,
          showNormal,
        );
        // Smaller numbers are errors.
        return result > 32;
      });
}
