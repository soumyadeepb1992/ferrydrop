import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'device_platform.dart';

final keepAwakeProvider = Provider(
  (ref) => KeepAwake(ref.watch(devicePlatformProvider)),
);

/// Keeps the device awake for as long as anything needs it.
class KeepAwake {
  KeepAwake(this._platform);

  final DevicePlatform _platform;
  final _reasons = <Object>{};

  Future<void> start(Object reason) async {
    if (!_reasons.add(reason) || _reasons.length > 1) return;
    await _attempt(_platform.startKeepingAwake);
  }

  Future<void> stop(Object reason) async {
    if (!_reasons.remove(reason) || _reasons.isNotEmpty) return;
    await _attempt(_platform.stopKeepingAwake);
  }

  /// Transfers still work on a system that refuses, so carry on.
  Future<void> _attempt(Future<void> Function() action) async {
    try {
      await action();
    } on Exception catch (error) {
      debugPrint('Could not change whether the device stays awake: $error');
    }
  }
}
