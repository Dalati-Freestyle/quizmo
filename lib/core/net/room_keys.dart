/// The keys of the encrypted rooms this device knows (#228).
///
/// A key is for one room on one server; it is never part of an address and
/// never logged. A guest's device keeps it for at most [RoomKeys.keptFor], so
/// a reload does not ask for the code again; the host keeps its own key in
/// memory only.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'session_uri.dart';

/// Where a device keeps the keys between two starts.
abstract interface class RoomKeyStorage {
  /// The stored text, or `null`.
  Future<String?> read();

  /// Stores [text]; `null` removes it.
  Future<void> write(String? text);
}

typedef _Entry = ({Uint8List key, DateTime? until});

/// The room keys of this device.
abstract final class RoomKeys {
  static final _keys = <String, _Entry>{};

  /// How long a key is kept: no room lives longer.
  static const keptFor = Duration(hours: 12);

  /// Set by the app; without it keys live in memory only.
  static RoomKeyStorage? storage;
  static Future<void>? _loading;

  static String? _nameOf(Uri uri) =>
      isInternetSession(uri) ? '${uri.origin}|${uri.pathSegments[1]}' : null;

  /// Reads the keys kept from earlier, once.
  static Future<void> load() => _loading ??= _load();

  static Future<void> _load() async {
    try {
      final text = await storage?.read();
      if (text == null) return;
      final now = DateTime.now();
      for (final entry in jsonDecode(text) as List<dynamic>) {
        if (entry case {
          'room': final String room,
          'key': final String key,
          'until': final int until,
        }) {
          final end = DateTime.fromMillisecondsSinceEpoch(until);
          final bytes = base64Decode(key);
          if (end.isBefore(now) ||
              end.isAfter(now.add(keptFor)) ||
              bytes.length != 32) {
            continue;
          }
          _keys.putIfAbsent(room, () => (key: bytes, until: end));
        }
      }
    } on Object {
      // Unreadable: the device asks for the code again.
    }
  }

  static Future<void> _save() async {
    final kept = [
      for (final MapEntry(key: room, value: entry) in _keys.entries)
        if (entry.until case final until?)
          {
            'room': room,
            'key': base64Encode(entry.key),
            'until': until.millisecondsSinceEpoch,
          },
    ];
    try {
      await storage?.write(kept.isEmpty ? null : jsonEncode(kept));
    } on Object {
      // Not kept: it counts for this run of the app.
    }
  }

  /// Uses [key] for the room behind [room] (any address of it) from now on;
  /// `null` forgets it. In memory only, as for the host's own room.
  static void use(Uri room, Uint8List? key) {
    final name = _nameOf(room);
    if (name == null) throw ArgumentError('Only internet rooms have a key.');
    if (key == null) {
      _keys.remove(name);
    } else {
      _keys[name] = (key: key, until: null);
    }
  }

  /// Uses [key] as [use] and keeps it for a reload.
  static Future<void> keep(Uri room, Uint8List key) async {
    await load();
    final name = _nameOf(room);
    if (name == null) throw ArgumentError('Only internet rooms have a key.');
    // The host's own key stays the host's.
    if (_keys[name] case (key: _, until: null)) return;
    _keys[name] = (key: key, until: DateTime.now().add(keptFor));
    await _save();
  }

  /// The device left the room behind [room] or the code was wrong: forgets a
  /// key added with [keep], never the one of a room this device hosts.
  static Future<void> forget(Uri room) async {
    final name = _nameOf(room);
    if (name == null || _keys[name]?.until == null) return;
    _keys.remove(name);
    await _save();
  }

  /// The key for the room behind [uri]. Games in the local network have
  /// none and are never encrypted.
  static Uint8List? of(Uri uri) {
    final name = _nameOf(uri);
    final entry = name == null ? null : _keys[name];
    if (entry?.until?.isBefore(DateTime.now()) ?? false) {
      _keys.remove(name);
      return null;
    }
    return entry?.key;
  }

  /// Forgets everything in memory (tests).
  static void reset({RoomKeyStorage? storage}) {
    _keys.clear();
    _loading = null;
    RoomKeys.storage = storage;
  }
}

/// What both sides of an encrypted connection must agree on without sending
/// it: a connection made for one room is worth nothing in another.
List<int> roomPrologue(Uri server, String room) =>
    utf8.encode('quizmo/room/1|${server.origin}|$room');
