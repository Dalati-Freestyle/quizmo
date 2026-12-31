/// Where a device keeps the key of the fixed meme sets (#228).
library;

import '../../../core/crypto/library_key.dart';

/// What is kept: the key, the highest catalog number seen with it, and
/// whether another device sent it.
typedef StoredLibraryKey = ({LibraryKey key, int newest, bool received});

/// Reads and writes the key of this device.
abstract interface class LibraryKeyVault {
  /// The stored key, or `null`. Throws when it cannot be read.
  Future<StoredLibraryKey?> read();

  /// Stores [entry] and returns the key as this device uses it from now on: a
  /// browser keeps one that nobody can read. Throws when nothing is stored.
  Future<LibraryKey> write(StoredLibraryKey entry);

  /// Removes the key.
  Future<void> delete();
}
