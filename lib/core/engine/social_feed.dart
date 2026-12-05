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
  var _nextId = 0;

  /// Accepted reactions, anonymous.
  Stream<Reaction> get reactions => _reactions.stream;

  /// The chat after every change.
  Stream<List<ChatEntry>> get chatChanges => _chat.stream;

  /// The last [chatHistory] messages, oldest first.
  List<ChatEntry> get chat => List.unmodifiable(_entries);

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

  /// Posts [raw] of [playerId] at host time [now], or says why not.
  SocialRefusal? post(GameState game, String playerId, String raw, int now) {
    final player = game.players[playerId];
    if (player == null || !game.chatOpen) return SocialRefusal.chatClosed;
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
    _entries.add(
      ChatEntry(
        id: 'c${_nextId++}',
        playerId: playerId,
        name: player.name,
        teamId: player.teamId,
        text: text,
        atMicros: now,
      ),
    );
    if (_entries.length > chatHistory) {
      _entries.removeRange(0, _entries.length - chatHistory);
    }
    _chat.add(chat);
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
  }

  Future<void> close() async {
    await _reactions.close();
    await _chat.close();
  }
}
