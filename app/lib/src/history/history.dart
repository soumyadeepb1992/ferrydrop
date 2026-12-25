import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

final historyStoreProvider = Provider((ref) => const HistoryStore());

/// What was sent and received, newest first. Kept on this device only.
final historyProvider =
    AsyncNotifierProvider<HistoryNotifier, List<HistoryEntry>>(
      HistoryNotifier.new,
    );

enum HistoryState { running, done, stopped }

class HistoryEntry {
  const HistoryEntry({
    required this.id,
    required this.isIncoming,
    required this.deviceName,
    required this.title,
    required this.fileCount,
    required this.totalBytes,
    required this.time,
    this.state = HistoryState.running,
    this.failure,
    this.paths = const [],
  });

  /// Throws a [TypeError] if something is missing.
  factory HistoryEntry.fromJson(Map<String, Object?> json) {
    final state = HistoryState.values.asNameMap()[json['state']];
    final failure = TransferFailure.values.asNameMap()[json['failure']];
    // The app was closed before the transfer ended.
    final wasRunning = state == HistoryState.running;
    return HistoryEntry(
      id: json['id']! as String,
      isIncoming: json['incoming']! as bool,
      deviceName: json['device']! as String,
      title: json['title']! as String,
      fileCount: json['files']! as int,
      totalBytes: json['bytes']! as int,
      time: DateTime.fromMillisecondsSinceEpoch(json['time']! as int),
      state: wasRunning ? HistoryState.stopped : state!,
      failure: wasRunning ? TransferFailure.connectionLost : failure,
      paths: (json['paths']! as List).cast<String>().toList(),
    );
  }

  /// How many files of one transfer can be opened from the history. Keeps it
  /// small when someone sends thousands of photos.
  static const maxPaths = 200;

  final String id;
  final bool isIncoming;

  /// The device at the other end.
  final String deviceName;

  /// The file's name, or how many files there were.
  final String title;
  final int fileCount;
  final int totalBytes;

  /// When it ended or, until then, started.
  final DateTime time;
  final HistoryState state;
  final TransferFailure? failure;

  /// Where the received files are, up to [maxPaths].
  final List<String> paths;

  Map<String, Object?> toJson() => {
    'id': id,
    'incoming': isIncoming,
    'device': deviceName,
    'title': title,
    'files': fileCount,
    'bytes': totalBytes,
    'time': time.millisecondsSinceEpoch,
    'state': state.name,
    'failure': failure?.name,
    'paths': paths,
  };
}

class HistoryNotifier extends AsyncNotifier<List<HistoryEntry>> {
  static const _limit = 300;

  Future<void> _lastWrite = Future.value();

  @override
  Future<List<HistoryEntry>> build() async {
    final saved = await ref.watch(historyStoreProvider).read();
    if (saved == null) return const [];
    try {
      return [
        for (final entry in jsonDecode(saved) as List)
          HistoryEntry.fromJson(entry as Map<String, Object?>),
      ];
    } on Object catch (error) {
      // Damaged. An empty history is better than an app that does not start.
      debugPrint('Could not read the history: $error');
      return const [];
    }
  }

  /// Adds [entry] on top. It replaces an unfinished one with the same ID.
  Future<void> save(HistoryEntry entry) => _change(
    (entries) => [
      entry,
      ...entries
          .where((e) => e.id != entry.id || e.state == HistoryState.done)
          .take(_limit - 1),
    ],
  );

  /// Forgets [entry]. The files stay where they are.
  Future<void> remove(HistoryEntry entry) =>
      _change((entries) => [...entries.where((e) => e != entry)]);

  /// Forgets everything except what is still running.
  Future<void> clear() => _change(
    (entries) => [...entries.where((e) => e.state == HistoryState.running)],
  );

  Future<void> _change(
    List<HistoryEntry> Function(List<HistoryEntry> entries) change,
  ) async {
    final entries = await future;
    if (!ref.mounted) return;
    // Another change may have come first.
    final changed = change(state.value ?? entries);
    state = AsyncData(changed);
    final store = ref.read(historyStoreProvider);
    // One after another, so that an older list cannot overwrite a newer one.
    await (_lastWrite = _lastWrite.then((_) async {
      try {
        await store.write(jsonEncode(changed));
      } on Exception catch (error) {
        debugPrint('Could not save the history: $error');
      }
    }));
  }
}

/// Keeps the history in the app's own folder, which other apps cannot read on
/// a phone.
class HistoryStore {
  const HistoryStore();

  static Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/history.json');

  Future<String?> read() async {
    try {
      final file = await _file();
      return await file.exists() ? await file.readAsString() : null;
    } on Exception catch (error) {
      debugPrint('Could not read the history: $error');
      return null;
    }
  }

  Future<void> write(String text) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    // A crash while writing must not damage the old history.
    final draft = File('${file.path}.new');
    await draft.writeAsString(text, flush: true);
    await draft.rename(file.path);
  }
}

/// Forgets everything when the app closes. For tests.
@visibleForTesting
class InMemoryHistoryStore implements HistoryStore {
  String? text;

  @override
  Future<String?> read() async => text;

  @override
  Future<void> write(String text) async => this.text = text;
}
