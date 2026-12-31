/// Awards at the end of a game (#165): short honours from the course of the
/// game, so not only the winner has a moment. Derived, never part of a quiz.
library;

import 'package:equatable/equatable.dart';

import 'json.dart';

/// Who won an award: a player, or a team where teams play.
final class AwardWinner extends Equatable {
  /// Creates a winner.
  const AwardWinner({required this.id, required this.name});

  /// Restores a winner from [json].
  factory AwardWinner.fromJson(JsonMap json) =>
      AwardWinner(id: json.readString('id'), name: json.readString('name'));

  /// Player or team id.
  final String id;
  final String name;

  /// Serializes the winner.
  JsonMap toJson() => {'id': id, 'name': name};

  @override
  List<Object?> get props => [id, name];
}

/// One award; every kind holds its own value.
sealed class Award extends Equatable {
  const Award({required this.winners, this.question});

  /// Restores an award from [json]; `null` for a kind of a newer version.
  static Award? fromJson(JsonMap json) {
    final winners = json.readList('winners', AwardWinner.fromJson);
    final question = json.readStringOrNull('question');
    return switch (json.readString('type')) {
      'fastestBuzzer' => FastestBuzzerAward(
        winners: winners,
        question: question,
        elapsedMicros: json.readInt('elapsedMicros'),
      ),
      'bullseye' => BullseyeAward(
        winners: winners,
        question: question,
        answer: json.readString('answer'),
      ),
      'comeback' => ComebackAward(
        winners: winners,
        from: json.readInt('from'),
        to: json.readInt('to'),
      ),
      'streak' => StreakAward(winners: winners, count: json.readInt('count')),
      'snowflake' => SnowflakeAward(
        winners: winners,
        count: json.readInt('count'),
      ),
      'boldStake' => BoldStakeAward(
        winners: winners,
        question: question,
        chips: json.readInt('chips'),
      ),
      'topMeme' => TopMemeAward(
        winners: winners,
        round: json.readInt('round'),
        likes: json.readInt('likes'),
        buddies: json.readInt('buddies'),
      ),
      'memeFinale' => MemeFinaleAward(
        winners: winners,
        votes: json.readInt('votes'),
      ),
      _ => null,
    };
  }

  /// Everybody who shares it.
  final List<AwardWinner> winners;

  /// The question it was won with, if it was one.
  final String? question;

  JsonMap _json(String type, JsonMap values) => {
    'type': type,
    'winners': [for (final winner in winners) winner.toJson()],
    'question': ?question,
    ...values,
  };

  /// Serializes the award.
  JsonMap toJson();
}

/// The shortest reaction at the buzzer.
final class FastestBuzzerAward extends Award {
  const FastestBuzzerAward({
    required super.winners,
    required this.elapsedMicros,
    super.question,
  });
  final int elapsedMicros;
  @override
  JsonMap toJson() => _json('fastestBuzzer', {'elapsedMicros': elapsedMicros});
  @override
  List<Object?> get props => [winners, question, elapsedMicros];
}

/// The closest guess: an estimate, a place on the map, a spot on a picture.
final class BullseyeAward extends Award {
  const BullseyeAward({
    required super.winners,
    required this.answer,
    super.question,
  });

  /// The guess as people read it.
  final String answer;
  @override
  JsonMap toJson() => _json('bullseye', {'answer': answer});
  @override
  List<Object?> get props => [winners, question, answer];
}

/// The most places gained from the lowest standing to the end.
final class ComebackAward extends Award {
  const ComebackAward({
    required super.winners,
    required this.from,
    required this.to,
  });
  final int from;
  final int to;
  @override
  JsonMap toJson() => _json('comeback', {'from': from, 'to': to});
  @override
  List<Object?> get props => [winners, from, to];
}

/// The most right answers in a row.
final class StreakAward extends Award {
  const StreakAward({required super.winners, required this.count});
  final int count;
  @override
  JsonMap toJson() => _json('streak', {'count': count});
  @override
  List<Object?> get props => [winners, count];
}

/// The most rarest answers in Biggest Snowflake.
final class SnowflakeAward extends Award {
  const SnowflakeAward({required super.winners, required this.count});
  final int count;
  @override
  JsonMap toJson() => _json('snowflake', {'count': count});
  @override
  List<Object?> get props => [winners, count];
}

/// The highest all-in that was won in Pokerchips.
final class BoldStakeAward extends Award {
  const BoldStakeAward({
    required super.winners,
    required this.chips,
    super.question,
  });
  final int chips;
  @override
  JsonMap toJson() => _json('boldStake', {'chips': chips});
  @override
  List<Object?> get props => [winners, question, chips];
}

/// The meme of a party people liked most.
final class TopMemeAward extends Award {
  const TopMemeAward({
    required super.winners,
    required this.round,
    required this.likes,
    required this.buddies,
  });
  final int round;
  final int likes;
  final int buddies;
  @override
  JsonMap toJson() =>
      _json('topMeme', {'round': round, 'likes': likes, 'buddies': buddies});
  @override
  List<Object?> get props => [winners, round, likes, buddies];
}

/// The "Meme des Abends": the winner of the finale of a party (#245).
final class MemeFinaleAward extends Award {
  const MemeFinaleAward({required super.winners, required this.votes});

  /// Votes the meme got.
  final int votes;
  @override
  JsonMap toJson() => _json('memeFinale', {'votes': votes});
  @override
  List<Object?> get props => [winners, votes];
}
