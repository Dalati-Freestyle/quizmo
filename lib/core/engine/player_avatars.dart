/// The own pictures of the players (#167) on the host: in memory for this
/// lobby only, never in the server log, the report or the recovery.
library;

import 'dart:typed_data';

import '../models/models.dart';

/// Keeps one small picture per player and refuses everything else.
final class PlayerAvatars {
  /// Largest picture in bytes; its Base64 fits into one 64 KB frame.
  static const maxBytes = 40 * 1024;

  /// Largest width and height in pixels.
  static const maxSide = 256;

  final Map<String, MediaAsset> _byPlayer = {};
  final Set<String> _blocked = {};

  /// Stores [bytes] as the picture of [playerId]; `null` when it is refused:
  /// too large, no JPEG, with metadata (where was it taken?), or because the
  /// host took this player's picture away.
  MediaAsset? store(String playerId, Uint8List bytes) {
    if (_blocked.contains(playerId) || bytes.length > maxBytes) return null;
    final size = plainJpegSize(bytes);
    if (size == null || size.$1 > maxSide || size.$2 > maxSide) return null;
    return _byPlayer[playerId] = MediaAsset.upload(bytes, 'jpg');
  }

  /// The bytes of the picture [id].
  Uint8List? bytesOf(String id) =>
      _byPlayer.values.where((asset) => asset.id == id).firstOrNull?.bytes;

  /// Forgets the picture of [playerId]; with [block] no new one is taken
  /// until the lobby ends.
  void remove(String playerId, {bool block = false}) {
    _byPlayer.remove(playerId);
    if (block) _blocked.add(playerId);
  }

  /// Forgets every picture.
  void clear() => _byPlayer.clear();

  /// Forgets the pictures of players who left for good.
  void keep(Iterable<String> playerIds) {
    final ids = playerIds.toSet();
    _byPlayer.removeWhere((id, _) => !ids.contains(id));
  }

  /// Takes over the pictures of [other]: the next quiz of the same lobby.
  void adopt(PlayerAvatars other) {
    if (identical(this, other)) return;
    _byPlayer.addAll(other._byPlayer);
    _blocked.addAll(other._blocked);
  }
}

/// Width and height of a JPEG without EXIF or XMP data, `null` for anything
/// else.
(int, int)? plainJpegSize(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
  var at = 2;
  while (at + 9 < bytes.length) {
    if (bytes[at] != 0xFF) return null;
    final marker = bytes[at + 1];
    if (marker == 0xFF) {
      at++;
      continue;
    }
    // APP1 holds EXIF (place and device) or XMP, APP13 IPTC.
    if (marker == 0xE1 || marker == 0xED) return null;
    if (marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC) {
      final height = bytes[at + 5] << 8 | bytes[at + 6];
      final width = bytes[at + 7] << 8 | bytes[at + 8];
      return width == 0 || height == 0 ? null : (width, height);
    }
    final length = bytes[at + 2] << 8 | bytes[at + 3];
    if (length < 2) return null;
    at += 2 + length;
  }
  return null;
}
