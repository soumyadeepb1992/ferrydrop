import 'dart:async';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/device_platform.dart';
import 'theme_mode_provider.dart';

/// The name that other people see. It is stored only on this device.
final deviceNameProvider = AsyncNotifierProvider<DeviceNameNotifier, String>(
  DeviceNameNotifier.new,
);

class DeviceNameNotifier extends AsyncNotifier<String> {
  static const _key = 'device_name';

  @override
  Future<String> build() async {
    final saved = ref.watch(preferencesProvider).getString(_key);
    if (saved != null) return saved;
    return cleanDeviceName(
      await ref.watch(devicePlatformProvider).defaultDeviceName(),
    );
  }

  /// Saves [name]. An empty one restores the device's own name.
  void rename(String name) {
    final preferences = ref.read(preferencesProvider);
    if (name.trim().isEmpty) {
      unawaited(preferences.remove(_key).then((_) => ref.invalidateSelf()));
    } else {
      final clean = cleanDeviceName(name);
      state = AsyncData(clean);
      unawaited(preferences.setString(_key, clean));
    }
  }
}
