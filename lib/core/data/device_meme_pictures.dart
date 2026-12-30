import 'dart:async';
import 'dart:typed_data';

import '../models/models.dart';
import '../crypto/media_vault.dart';
import '../net/meme_server_store.dart';
import '../net/picture_memory.dart';

/// The pictures of this device's own meme library one by one (#216).
///
/// A browser cannot read its storage at the moment a view asks for the bytes
/// (`MediaSource` is synchronous, IndexedDB is not), so it used to read the
/// whole library into memory. This store looks like the one of a host that
/// streams, so the views load a picture when it comes up and forget it later.
final class DeviceMemePictures implements MemeServerStore {
  /// Creates the store; [read] gives the bytes of a picture from the storage
  /// of the device, `null` when they are gone.
  DeviceMemePictures(this._read, {int maxCacheBytes = 48 * 1024 * 1024})
    : _memory = PictureMemory(maxCacheBytes);

  final Future<Uint8List?> Function(String id) _read;
  final PictureMemory _memory;
  final _loading = <String, Future<Uint8List>>{};

  @override
  Future<List<MemeServerSetInfo>> catalog() async => const [];

  @override
  Future<MemeServerSet> loadSet(String setId) =>
      Future.error(const MemeServerException('Kein Server mit Meme-Sets.'));

  @override
  Future<BlockGrant?> grantOf(MediaAsset asset, Uri server) async => null;

  @override
  Uint8List? cachedAsset(String assetId) => _memory[assetId];

  @override
  Future<Uint8List> asset(String assetId) {
    if (_memory[assetId] case final bytes?) return Future.value(bytes);
    // A block, not an arrow: `remove` returns this very future, and
    // `whenComplete` would wait for it forever.
    return _loading[assetId] ??= _load(assetId).whenComplete(() {
      _loading.remove(assetId);
    });
  }

  Future<Uint8List> _load(String id) async {
    final bytes = await _read(id);
    if (bytes == null) {
      throw const MemeServerException('Diese Vorlage fehlt auf diesem Gerät.');
    }
    return _memory[id] = bytes;
  }
}
