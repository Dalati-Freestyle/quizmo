/// Social features of a session that are no part of the game: live reactions
/// (#106) and the player chat (#112). Neither enters `GameState` scores,
/// reports or recovery; only the host settings live in `GameState`.
library;

import 'package:characters/characters.dart';
import 'package:equatable/equatable.dart';

import 'display_name.dart';
import 'json.dart';

/// The fixed reactions players can send; no free text, nothing to moderate.
enum Reaction {
  clap('👏'),
  laugh('😂'),
  shock('😱'),
  fire('🔥'),
  think('🤔');

  const Reaction(this.emoji);

  final String emoji;

  static Reaction? fromName(String name) =>
      values.where((reaction) => reaction.name == name).firstOrNull;
}

/// When players may send reactions (host setting, not part of the quiz).
enum ReactionPolicy {
  off,

  /// Only while no answers are open, so nothing hints at an answer.
  betweenQuestions,

  /// Always; reactions stay anonymous on the TV.
  always;

  static ReactionPolicy fromName(String? name) => values.firstWhere(
    (policy) => policy.name == name,
    orElse: () => ReactionPolicy.betweenQuestions,
  );
}

/// Longest chat message in characters (grapheme clusters).
const int maxChatLength = 200;

/// [raw] as a chat text: invisible and control characters removed, white
/// space collapsed, at most [maxChatLength] characters. Plain text only.
String cleanChatText(String raw) {
  final cleaned = cleanDisplayName(raw.replaceAll(RegExp(r'\s+'), ' '));
  final characters = cleaned.characters;
  return characters.length <= maxChatLength
      ? cleaned
      : characters.take(maxChatLength).toString();
}

/// One message of the player chat.
final class ChatEntry extends Equatable {
  const ChatEntry({
    required this.id,
    required this.playerId,
    required this.name,
    required this.text,
    required this.atMicros,
    this.teamId,
  });

  factory ChatEntry.fromJson(JsonMap json) => ChatEntry(
    id: json.readString('id'),
    playerId: json.readString('playerId'),
    name: json.readString('name'),
    text: json.readString('text'),
    atMicros: json.readInt('atMicros'),
    teamId: json.readStringOrNull('teamId'),
  );

  final String id;
  final String playerId;

  /// Name of the player when the message was sent.
  final String name;

  /// Team of the player when the message was sent (for its colour).
  final String? teamId;
  final String text;

  /// Host time of the message.
  final int atMicros;

  JsonMap toJson() => {
    'id': id,
    'playerId': playerId,
    'name': name,
    'text': text,
    'atMicros': atMicros,
    if (teamId != null) 'teamId': teamId,
  };

  @override
  List<Object?> get props => [id, playerId, name, text, atMicros, teamId];
}
