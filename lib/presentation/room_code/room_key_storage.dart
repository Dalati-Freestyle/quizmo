/// Keeps the room keys of this device in the secure storage (#228), so a
/// reload of the page does not ask for the room code again.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/net/room_keys.dart';

/// The storage of the running app.
final class SecureRoomKeyStorage implements RoomKeyStorage {
  /// Creates the storage.
  const SecureRoomKeyStorage([this._storage = const FlutterSecureStorage()]);

  static const _key = 'quizmo.roomKeys.v1';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String? text) => text == null
      ? _storage.delete(key: _key)
      : _storage.write(key: _key, value: text);
}
