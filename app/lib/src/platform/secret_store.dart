import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

final secretStoreProvider = Provider((ref) => const SecretStore());

/// Keeps keys in the system's secure storage. Fails with a `PlatformException`
/// if there is none, or if it is locked.
class SecretStore {
  const SecretStore();

  static const _storage = FlutterSecureStorage(
    // The newer kind of keychain only accepts apps signed by a registered
    // developer, and the test builds are not.
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  Future<String?> read(String key) => _storage.read(key: key);

  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

/// Forgets everything when the app closes. For tests.
@visibleForTesting
class InMemorySecretStore implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}
