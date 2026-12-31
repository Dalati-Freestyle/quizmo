/// The key of the fixed meme sets on this device (#228). It is in no export,
/// no sync, no log and no backup of Quizmo.
library;

import 'package:flutter/foundation.dart';

import '../../../core/crypto/library_key.dart';
import 'library_key_vault.dart';

/// Reads and writes the key of this device.
class LibraryKeyStore {
  /// Creates the store.
  LibraryKeyStore([LibraryKeyVault? vault])
    : _vault = vault ?? createLibraryKeyVault();

  /// The store of this app.
  static LibraryKeyStore instance = LibraryKeyStore();

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useStore(LibraryKeyStore store) => instance = store;

  final LibraryKeyVault _vault;

  LibraryKey? _key;
  bool _received = false;

  /// The highest catalog number seen with this key.
  int newest = 0;
  bool _loaded = false;

  /// Whether this device may unlock others: it was given the key file. A
  /// device that another one unlocked must not pass the key on.
  bool get mayUnlockOthers => _key != null && !_received;

  /// The key, or `null` while this device has none.
  Future<LibraryKey?> load() async {
    if (_loaded) return _key;
    try {
      final entry = await _vault.read();
      _loaded = true;
      if (entry != null) {
        _key = entry.key;
        newest = entry.newest;
        _received = entry.received;
      }
    } on Object {
      // Unreadable: this device has no key.
    }
    return _key;
  }

  /// Whether [key] is the one of this device, also when its bytes cannot be
  /// read here.
  Future<bool> isSame(LibraryKey key) async =>
      await _key?.catalogBlock() == await key.catalogBlock();

  /// Takes [key] into use; `null` removes it. [received]: another device sent
  /// it. Throws when the storage refuses.
  Future<void> save(LibraryKey? key, {bool received = false}) async {
    if (key == null) {
      await _vault.delete();
      _key = null;
      newest = 0;
    } else {
      final number = await isSame(key) ? newest : 0;
      _key = await _vault.write((key: key, newest: number, received: received));
      newest = number;
    }
    _received = key != null && received;
    _loaded = true;
  }

  /// Notes that the server had the catalog [number].
  Future<void> noteNewest(LibraryKey key, int number) async {
    if (key != _key || number <= newest) return;
    newest = number;
    try {
      await _vault.write((key: key, newest: number, received: _received));
    } on Object {
      // Counts for this run of the app.
    }
  }
}
