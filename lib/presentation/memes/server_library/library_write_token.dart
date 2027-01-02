/// The write token for the meme sets on the own server (#260). Only installed
/// apps have one. It lies in the secure storage of the device and is in no
/// export, no sync, no log and no backup of Quizmo.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Reads and writes the token of this device.
class LibraryWriteTokenStore {
  /// Creates the store.
  LibraryWriteTokenStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  /// The store of this app.
  static LibraryWriteTokenStore instance = LibraryWriteTokenStore();

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useStore(LibraryWriteTokenStore store) => instance = store;

  static const _name = 'quizmo.libraryWriteToken.v1';
  final FlutterSecureStorage _storage;

  /// The token for the server at [origin]; `null` without one. A token never
  /// goes to another server than the one it was entered for.
  Future<String?> load(Uri origin) async {
    if (kIsWeb) return null;
    try {
      final raw = await _storage.read(key: _name);
      if (raw == null) return null;
      return switch (jsonDecode(raw)) {
        {'server': final String server, 'token': final String token}
            when server == origin.origin =>
          token,
        _ => null,
      };
    } on Object {
      return null;
    }
  }

  /// Stores [token] for the server at [origin]. Throws when the storage
  /// refuses.
  Future<void> save(Uri origin, String token) => _storage.write(
    key: _name,
    value: jsonEncode({'server': origin.origin, 'token': token}),
  );

  /// Forgets the token.
  Future<void> delete() => _storage.delete(key: _name);
}
