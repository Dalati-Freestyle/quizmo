/// Live reactions (#106) and the player chat (#112) of a session, kept in
/// memory next to the engine: never part of `GameState`, the report or the
/// recovery. The server enforces every rule and limit here, not the client.
library;

import 'dart:async';

import '../models/models.dart';

/// Why a reaction or chat message was refused (also the protocol code).
enum SocialRefusal {
  reactionsClosed,
  reactionThrottled,
  chatClosed,
  chatMuted,
  chatThrottled,
  chatInvalid,
}

final class SocialFeed {
  SocialFeed();

  /// Least time between two reactions of one player.
  static const reactionInterval = Duration(milliseconds: 1500);

  /// At most this many reactions of everybody per second reach the TV.
  static const reactionsPerSecond = 15;

  /// Least time between two chat messages of one player, and at most
  /// [chatBurst] messages per [chatWindow].
  static const chatInterval = Duration(seconds: 1);
  static const chatBurst = 5;
  static const chatWindow = Duration(seconds: 15);

  /// Messages kept in memory.
  static const chatHistory = 100;

  final _reactions = StreamController<Reaction>.broadcast(sync: true);
  final _chat = StreamController<List<ChatEntry>>.broadcast(sync: true);
  final Map<String, int> _lastReaction = {};
  int _secondStart = 0;
  int _secondCount = 0;
  final Map<String, List<int>> _chatTimes = {};
  final List<ChatEntry> _entries = [];

  /// The chats of the teams by team id (#189).
  final Map<String, List<ChatEntry>> _teamEntries = {};
  final _teamChat = StreamController<String>.broadcast(sync: true);
  var _nextId = 0;

  /// Accepted reactions, anonymous.
  Stream<Reaction> get reactions => _reactions.stream;

  /// The chat after every change.
  Stream<List<ChatEntry>> get chatChanges => _chat.stream;

  /// The last [chatHistory] messages, oldest first.
  List<ChatEntry> get chat => List.unmodifiable(_entries);

  /// The team whose chat changed. What a team writes goes to its members
  /// only: not to the host, TVs, other teams, the log or the report.
  Stream<String> get teamChatChanges => _teamChat.stream;

  /// The last [chatHistory] messages of the team [teamId], oldest first.
  List<ChatEntry> teamChat(String? teamId) =>
      List.unmodifiable(_teamEntries[teamId] ?? const <ChatEntry>[]);

  /// Accepts [reaction] of [playerId] at host time [now], or says why not.
  SocialRefusal? react(
    GameState game,
    String playerId,
    Reaction reaction,
    int now,
  ) {
    if (!game.players.containsKey(playerId) || !game.reactionsOpen) {
      return SocialRefusal.reactionsClosed;
    }
    final last = _lastReaction[playerId];
    if (last != null && now - last < reactionInterval.inMicroseconds) {
      return SocialRefusal.reactionThrottled;
    }
    if (now - _secondStart >= const Duration(seconds: 1).inMicroseconds) {
      _secondStart = now;
      _secondCount = 0;
    }
    if (_secondCount >= reactionsPerSecond) {
      return SocialRefusal.reactionThrottled;
    }
    _secondCount++;
    _lastReaction[playerId] = now;
    _reactions.add(reaction);
    return null;
  }

  /// Posts [raw] of [playerId] at host time [now], or says why not. With
  /// [toTeam] it goes to the chat of the player's team, which is open while
  /// questions run as well; both share the limits.
  SocialRefusal? post(
    GameState game,
    String playerId,
    String raw,
    int now, {
    bool toTeam = false,
  }) {
    final player = game.players[playerId];
    final team = toTeam && !game.recoveryPaused
        ? game.teamChatOf(playerId)
        : null;
    if (player == null || (toTeam ? team == null : !game.chatOpen)) {
      return SocialRefusal.chatClosed;
    }
    if (game.mutedPlayerIds.contains(playerId)) return SocialRefusal.chatMuted;
    final text = cleanChatText(raw);
    if (text.isEmpty) return SocialRefusal.chatInvalid;
    final times = _chatTimes.putIfAbsent(playerId, () => [])
      ..removeWhere((t) => now - t >= chatWindow.inMicroseconds);
    if ((times.isNotEmpty && now - times.last < chatInterval.inMicroseconds) ||
        times.length >= chatBurst) {
      return SocialRefusal.chatThrottled;
    }
    times.add(now);
    final entries = team == null
        ? _entries
        : _teamEntries.putIfAbsent(team, () => []);
    entries.add(
      ChatEntry(
        id: 'c${_nextId++}',
        playerId: playerId,
        name: player.name,
        teamId: player.teamId,
        text: text,
        atMicros: now,
      ),
    );
    if (entries.length > chatHistory) {
      entries.removeRange(0, entries.length - chatHistory);
    }
    if (team == null) {
      _chat.add(chat);
    } else {
      _teamChat.add(team);
    }
    return null;
  }

  /// The host deletes a message.
  void delete(String id) {
    final before = _entries.length;
    _entries.removeWhere((entry) => entry.id == id);
    if (_entries.length != before) _chat.add(chat);
  }

  /// The host removes every message of [playerId] (e.g. when muting).
  void deleteFrom(String playerId) {
    final before = _entries.length;
    _entries.removeWhere((entry) => entry.playerId == playerId);
    if (_entries.length != before) _chat.add(chat);
    for (final MapEntry(key: team, value: entries) in _teamEntries.entries) {
      final before = entries.length;
      entries.removeWhere((entry) => entry.playerId == playerId);
      if (entries.length != before) _teamChat.add(team);
    }
  }

  Future<void> close() async {
    await _reactions.close();
    await _chat.close();
    await _teamChat.close();
  }
}
