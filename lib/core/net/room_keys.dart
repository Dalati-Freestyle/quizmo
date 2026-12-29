/// The keys of the encrypted rooms this device knows (#228).
///
/// In memory only. A key is for one room on one server; it is never part of
/// an address and never logged.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'session_uri.dart';

/// The room keys of this device.
abstract final class RoomKeys {
  static final _keys = <String, Uint8List>{};

  static String? _nameOf(Uri uri) =>
      isInternetSession(uri) ? '${uri.origin}|${uri.pathSegments[1]}' : null;

  /// Uses [key] for the room behind [room] (any address of it) from now on;
  /// `null` forgets it.
  static void use(Uri room, Uint8List? key) {
    final name = _nameOf(room);
    if (name == null) throw ArgumentError('Only internet rooms have a key.');
    if (key == null) {
      _keys.remove(name);
    } else {
      _keys[name] = key;
    }
  }

  /// The key for the room behind [uri]. Games in the local network have
  /// none and are never encrypted.
  static Uint8List? of(Uri uri) {
    final name = _nameOf(uri);
    return name == null ? null : _keys[name];
  }
}

/// What both sides of an encrypted connection must agree on without sending
/// it: a connection made for one room is worth nothing in another.
List<int> roomPrologue(Uri server, String room) =>
    utf8.encode('quizmo/room/1|${server.origin}|$room');
