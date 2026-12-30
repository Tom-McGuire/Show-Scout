import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'rig_persistence_service.dart';

/// Production GUI [CredentialStore] backed by the OS Keychain (Windows
/// Credential Manager, macOS Keychain, Linux `libsecret`).
///
/// Kept separate from `rig_persistence_service.dart` so pure-Dart CLI workers
/// (`show_scout_cli`) compile with zero Flutter dependencies.
class OsKeychainSecretVault implements CredentialStore {
  OsKeychainSecretVault({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {
      // Non-fatal in headless environments without a running secret service.
    }
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (_) {}
  }
}
