/// The codes that carry a key from device to device (#228): shown as a QR
/// code, read by Quizmo out of a pasted, chosen or photographed picture.
///
/// They are no links on purpose. A camera would open a link in the browser,
/// and the browser hands everything behind `#` on to the page of a sign-in.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:equatable/equatable.dart';

import 'streaming_aead.dart';

/// A code somebody gave to Quizmo.
sealed class SessionCode extends Equatable {
  const SessionCode({
    required this.server,
    required this.room,
    required this.key,
  });

  /// Reads [text]; `null` when it is no code of Quizmo.
  ///
  /// Throws an [UnsupportedCodeException] for a code of a newer version.
  static SessionCode? tryParse(String text) {
    // Messengers and terminals wrap long lines.
    final parts = text.replaceAll(RegExp(r'\s'), '').split('|');
    if (parts.length < 2 || !_kinds.contains(parts[0])) return null;
    if (parts[1] != _version) {
      if (int.tryParse(parts[1]) case final int version when version > 1) {
        throw const UnsupportedCodeException();
      }
      return null;
    }
    if (parts.length != (parts[0] == RoomCode._kind ? 5 : 6)) return null;
    final server = serverOf(parts[2]);
    final key = keyOf(parts[4]);
    if (server == null || !_room.hasMatch(parts[3]) || key == null) return null;
    if (parts[0] == RoomCode._kind) {
      return RoomCode(server: server, room: parts[3], key: key);
    }
    if (!_screen.hasMatch(parts[5])) return null;
    return ScreenCode(
      server: server,
      room: parts[3],
      key: key,
      screen: parts[5],
    );
  }

  static const _version = '1';
  static const _kinds = {RoomCode._kind, ScreenCode._kind};
  static final _room = RegExp(r'^[A-Za-z0-9_-]{16,64}$');
  static final _screen = RegExp(r'^[A-Za-z0-9_-]{22}$');

  /// The server named in a code; `null` for anything but a plain origin.
  static Uri? serverOf(String text) {
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    final local = uri.host == 'localhost' || uri.host == '127.0.0.1';
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && local)) return null;
    // Only the server: nothing may be smuggled in behind it.
    return uri.toString() == uri.origin ? uri : null;
  }

  /// The 32 bytes of a key in a code, or `null`.
  static Uint8List? keyOf(String text) {
    if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(text)) return null;
    try {
      return base64Url.decode(base64Url.normalize(text));
    } on FormatException {
      return null;
    }
  }

  /// The server (an origin).
  final Uri server;

  /// Id of the room on the server.
  final String room;

  /// 32 secret bytes.
  final Uint8List key;

  /// The text inside the QR code.
  String get text;

  String _textOf(String kind, [String? more]) => [
    kind,
    _version,
    server.origin,
    room,
    base64UrlEncode(key).replaceAll('=', ''),
    ?more,
  ].join('|');

  // Never print the key.
  @override
  String toString() => '$runtimeType(…)';

  @override
  bool? get stringify => false;
}

/// The key of a room, shown by the host. One code serves every guest.
final class RoomCode extends SessionCode {
  /// Creates the code.
  const RoomCode({
    required super.server,
    required super.room,
    required super.key,
  });

  static const _kind = 'QUIZMO-ROOM';

  @override
  String get text => _textOf(_kind);

  @override
  List<Object?> get props => [server, room, key];
}

/// The one-time key of a TV, shown by the TV itself. A device in the room
/// that reads it sends the TV the key of the room, sealed with this one.
final class ScreenCode extends SessionCode {
  /// Creates the code.
  const ScreenCode({
    required super.server,
    required super.room,
    required super.key,
    required this.screen,
  });

  /// A new code for a TV in [room].
  factory ScreenCode.random({required Uri server, required String room}) =>
      ScreenCode(
        server: server,
        room: room,
        key: randomBytes(32),
        screen: base64UrlEncode(randomBytes(16)).replaceAll('=', ''),
      );

  static const _kind = 'QUIZMO-TV';

  /// Address of the waiting TV at the relay; not secret.
  final String screen;

  /// The number the TV shows, so that nobody lets in a TV of somebody else.
  /// The key only goes into it hashed.
  String get checkNumber {
    final hash = sha256.convert([
      ...utf8.encode('quizmo/screen/1|$room|$screen|'),
      ...key,
    ]).bytes;
    final number = (hash[0] << 16 | hash[1] << 8 | hash[2]) % 1000000;
    final digits = '$number'.padLeft(6, '0');
    return '${digits.substring(0, 3)} ${digits.substring(3)}';
  }

  @override
  String get text => _textOf(_kind, screen);

  @override
  List<Object?> get props => [server, room, key, screen];
}

/// A code of a newer Quizmo: this one needs an update.
final class UnsupportedCodeException implements Exception {
  /// Creates the exception.
  const UnsupportedCodeException();

  @override
  String toString() => 'UnsupportedCodeException';
}
