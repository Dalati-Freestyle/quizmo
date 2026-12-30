import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/net/lan_discovery.dart' show probeLanHost;
import '../../core/net/session_uri.dart';

/// What the next start of the app does with the last game.
enum SavedSessionUse {
  /// Goes back into it.
  playing,

  /// Shows the main menu; "join as a player" goes back into it.
  menu,

  /// The host closed it: only a new link to the same game goes back into it.
  closed,
}

final class SavedPlayerSession {
  const SavedPlayerSession({
    required this.host,
    required this.name,
    required this.playerId,
    required this.token,
    this.use = SavedSessionUse.playing,
  });
  final Uri host;
  final String name;
  final String playerId;
  final String token;
  final SavedSessionUse use;

  SavedPlayerSession usedAs(SavedSessionUse use) => SavedPlayerSession(
    host: host,
    name: name,
    playerId: playerId,
    token: token,
    use: use,
  );
}

/// Whether the game at [host] still runs, asked before the app opens it at its
/// start; [closed] when its server says that it is over.
Future<({bool open, bool closed})> askForGame(
  Uri host, {
  http.Client? client,
}) async {
  if (!isInternetSession(host)) {
    return (open: await probeLanHost(host), closed: false);
  }
  final asking = client ?? http.Client();
  try {
    final room = sessionUri(host);
    final answer = await asking
        .get(room.replace(path: '${room.path}/status'))
        .timeout(const Duration(seconds: 3));
    final closed = answer.statusCode == 410;
    // Anything else (a restart, a sign-in in front of it) is for the player
    // page to find out.
    return (open: !closed, closed: closed);
  } on Object {
    return (open: false, closed: false);
  } finally {
    if (client == null) asking.close();
  }
}

class PlayerSessionStore {
  static const _key = 'quizmo.player-session.v1';
  late final _preferences = SharedPreferencesAsync();

  Future<SavedPlayerSession?> read() async {
    final value = await _preferences.getString(_key);
    if (value == null) return null;
    try {
      final json = jsonDecode(value) as Map<String, dynamic>;
      return SavedPlayerSession(
        host: Uri.parse(json['host'] as String),
        name: json['name'] as String,
        playerId: json['playerId'] as String,
        token: json['token'] as String,
        use: SavedSessionUse.values.firstWhere(
          (use) => use.name == json['use'],
          orElse: () => SavedSessionUse.playing,
        ),
      );
    } on Object {
      await clear();
      return null;
    }
  }

  Future<void> save(SavedPlayerSession session) => _preferences.setString(
    _key,
    jsonEncode({
      'host': session.host.toString(),
      'name': session.name,
      'playerId': session.playerId,
      'token': session.token,
      'use': session.use.name,
    }),
  );

  Future<void> clear() => _preferences.remove(_key);
}
