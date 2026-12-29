/// Keeps the key of the fixed meme sets in the secure storage of this device
/// (#228). It is in no export, no sync, no log and no backup of Quizmo.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/crypto/library_key.dart';

/// Reads and writes the key of this device.
class LibraryKeyStore {
  /// Creates the store.
  LibraryKeyStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  /// The store of this app.
  static LibraryKeyStore instance = LibraryKeyStore();

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useStore(LibraryKeyStore store) => instance = store;

  static const _name = 'quizmo.libraryKey.v1';
  final FlutterSecureStorage _storage;

  LibraryKey? _key;

  /// The highest catalog number seen with this key.
  int newest = 0;
  bool _loaded = false;

  /// The key, or `null` while this device has none.
  Future<LibraryKey?> load() async {
    if (_loaded) return _key;
    try {
      final raw = await _storage.read(key: _name);
      _loaded = true;
      if (raw != null) {
        final json = jsonDecode(raw) as Map<String, dynamic>;
        _key = LibraryKey.tryParse(json['key'] as String);
        newest = json['newest'] as int? ?? 0;
      }
    } on Object {
      // Unreadable: this device has no key.
    }
    return _key;
  }

  /// Takes [key] into use; `null` removes it. Throws when the storage
  /// refuses.
  Future<void> save(LibraryKey? key) async {
    if (key == null) {
      await _storage.delete(key: _name);
      newest = 0;
    } else {
      if (key != _key) newest = 0;
      await _write(key);
    }
    _key = key;
    _loaded = true;
  }

  /// Notes that the server had the catalog [number].
  Future<void> noteNewest(LibraryKey key, int number) async {
    if (key != _key || number <= newest) return;
    newest = number;
    try {
      await _write(key);
    } on Object {
      // Counts for this run of the app.
    }
  }

  Future<void> _write(LibraryKey key) => _storage.write(
    key: _name,
    value: jsonEncode({'key': key.text, 'newest': newest}),
  );
}
