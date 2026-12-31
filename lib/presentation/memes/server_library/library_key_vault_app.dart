/// Installed apps: the key lies in the secure storage of the device.
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/crypto/library_key.dart';
import 'library_key_vault_contract.dart';

/// The vault of this device.
LibraryKeyVault createLibraryKeyVault() => const SecureLibraryKeyVault();

/// [LibraryKeyVault] in the secure storage.
final class SecureLibraryKeyVault implements LibraryKeyVault {
  /// Creates the vault.
  const SecureLibraryKeyVault([this._storage = const FlutterSecureStorage()]);

  static const _name = 'quizmo.libraryKey.v1';
  final FlutterSecureStorage _storage;

  @override
  Future<StoredLibraryKey?> read() async {
    final raw = await _storage.read(key: _name);
    if (raw == null) return null;
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final key = LibraryKey.tryParse(json['key'] as String);
    return key == null
        ? null
        : (
            key: key,
            newest: json['newest'] as int? ?? 0,
            received: json['received'] == true,
          );
  }

  @override
  Future<LibraryKey> write(StoredLibraryKey entry) async {
    await _storage.write(
      key: _name,
      value: jsonEncode({
        'key': entry.key.text,
        'newest': entry.newest,
        if (entry.received) 'received': true,
      }),
    );
    return entry.key;
  }

  @override
  Future<void> delete() => _storage.delete(key: _name);
}
