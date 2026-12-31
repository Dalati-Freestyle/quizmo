/// Awards at the end (#165), from games played through the engine.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/data/quiz_awards.dart';
import 'package:quizmo/core/data/session_report.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

const _epoch = 1700000000000000;

void main() {
  late QuizEngineBloc engine;
  var now = _epoch;
  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  GameState game() => engine.state.game;
  List<Award> awards() => buildGameProtocol(game(), title: 'Quiz').awards;
  T? find<T extends Award>() => awards().whereType<T>().firstOrNull;
  String names(Award? award) => [
    for (final winner in award?.winners ?? const <AwardWinner>[]) winner.name,
  ].join(',');

  Future<void> start(
    List<Question> questions, {
    Map<String, String?> players = const {'a': null, 'b': null, 'c': null},
    int? chips,
  }) async {
    now = _epoch;
    final teams = {for (final team in players.values) ?team};
    engine = QuizEngineBloc(
      questionBank: questions,
      now: () => now,
      pokerStartingChips: chips,
      mode: teams.isEmpty ? const SoloMode() : const TeamMode(),
      teams: {for (final team in teams) team: Team(id: team, name: 'T$team')},
    );
    addTearDown(engine.close);
    for (final entry in players.entries) {
      await send(
        PlayerJoinedEvent(
          Player(
            id: entry.key,
            name: entry.key.toUpperCase(),
            teamId: entry.value,
          ),
        ),
      );
    }
    await send(const StartGameEvent());
  }

  Future<void> submit(AnswerSubmission answer) =>
      send(SubmitAnswerEvent(answer));

  Future<void> trueFalse(String question, Map<String, bool> answers) async {
    await send(StartRoundEvent(question));
    now += 1000000;
    for (final entry in answers.entries) {
      await submit(
        TrueFalseAnswer(
          playerId: entry.key,
          questionId: question,
          clientTimestampMicros: now,
          clockOffsetMicros: 0,
          value: entry.value,
        ),
      );
    }
    await send(const EndRoundEvent());
    now += 1000000;
  }

  List<Question> facts(int count) => [
    for (var i = 1; i <= count; i++)
      TrueFalseQuestion(id: 'q$i', prompt: 'Q$i', correctAnswer: true),
  ];

  test('streak and comeback, but not for a short game', () async {
    await start(facts(6));
    // A falls behind, then answers everything right.
    await trueFalse('q1', {'a': false, 'b': true, 'c': true});
    await trueFalse('q2', {'a': true, 'b': true, 'c': false});
    expect(awards(), isEmpty, reason: 'two questions are too few');
    await trueFalse('q3', {'a': true, 'b': false, 'c': false});
    await trueFalse('q4', {'a': true, 'b': false, 'c': false});
    await trueFalse('q5', {'a': true, 'b': false, 'c': true});
    final streak = find<StreakAward>()!;
    expect((names(streak), streak.count), ('A', 4));
    final comeback = find<ComebackAward>()!;
    expect((names(comeback), comeback.from, comeback.to), ('A', 3, 1));
    await send(const SetShowAwardsEvent(false));
    expect(awards(), isEmpty);
  });

  test('teams win streaks together; what everybody has is no award', () async {
    await start(facts(3), players: {'a': 'x', 'b': 'x', 'c': 'y'});
    await trueFalse('q1', {'a': true, 'c': true});
    await trueFalse('q2', {'b': true, 'c': true});
    await trueFalse('q3', {'a': true, 'c': true});
    expect(find<StreakAward>(), isNull);
  });

  test('the closest guess of all questions, shared when equal', () async {
    await start([
      const EstimationQuestion(
        id: 'q1',
        prompt: 'How many?',
        correctValue: 200,
        unit: 'm',
      ),
      const LocationQuestion(
        id: 'q2',
        prompt: 'Where?',
        target: GeoPoint(52.5, 13.4),
      ),
      ...facts(3).skip(2),
    ]);
    Future<void> guess(String player, double value) => submit(
      EstimationAnswer(
        playerId: player,
        questionId: 'q1',
        clientTimestampMicros: now,
        clockOffsetMicros: 0,
        value: value,
      ),
    );
    await send(const StartRoundEvent('q1'));
    await guess('a', 190);
    await guess('b', 210);
    await guess('c', 400);
    await send(const EndRoundEvent());
    await send(const StartRoundEvent('q2'));
    await submit(
      LocationAnswer(
        playerId: 'c',
        questionId: 'q2',
        clientTimestampMicros: now,
        clockOffsetMicros: 0,
        latitude: 48.1,
        longitude: 11.6,
      ),
    );
    await send(const EndRoundEvent());
    await trueFalse('q3', {'a': true});
    final award = find<BullseyeAward>()!;
    expect(names(award), 'A,B');
    expect(award.question, 'How many?');
    expect(award.answer, contains('190 m'));
  });

  test('the fastest buzzer by host time, not one judged wrong', () async {
    await start([
      const BuzzerQuestion(id: 'q1', prompt: 'Buzz'),
      ...facts(3).skip(1),
    ]);
    await send(const StartRoundEvent('q1'));
    Future<void> buzz(String player, int after) => send(
      BuzzerPressEvent(
        BuzzerPress(
          playerId: player,
          questionId: 'q1',
          clientTimestampMicros: _epoch + after,
          clockOffsetMicros: 0,
        ),
      ),
    );
    now = _epoch + 900000;
    // The grace window for presses under way is over.
    await buzz('a', 400000);
    await send(const LockBuzzerEvent());
    await send(const JudgeBuzzerEvent(wasCorrect: false));
    await send(const ReopenBuzzerEvent());
    // The buzzer opens again and counts from there.
    now += 1000000;
    await buzz('b', 1500000);
    await send(const LockBuzzerEvent());
    await send(const JudgeBuzzerEvent(wasCorrect: true));
    now += 1000000;
    await trueFalse('q2', {'a': true});
    await trueFalse('q3', {'a': true});
    final award = find<FastestBuzzerAward>()!;
    expect(names(award), 'B');
    expect(award.elapsedMicros, 600000);
  });

  test('every award survives the wire; unknown kinds are skipped', () {
    const winner = [AwardWinner(id: 'a', name: 'A')];
    for (final award in const <Award>[
      FastestBuzzerAward(winners: winner, elapsedMicros: 5, question: 'q'),
      BullseyeAward(winners: winner, answer: '5 m', question: 'q'),
      ComebackAward(winners: winner, from: 5, to: 1),
      StreakAward(winners: winner, count: 4),
      SnowflakeAward(winners: winner, count: 3),
      BoldStakeAward(winners: winner, chips: 100, question: 'q'),
      TopMemeAward(winners: winner, round: 1, likes: 2, buddies: 1),
    ]) {
      final json =
          jsonDecode(jsonEncode(award.toJson())) as Map<String, dynamic>;
      expect(Award.fromJson(json), award);
      expect(Award.fromJson({...json, 'type': 'future'}), isNull);
    }
  });

  test('the top meme of a party', () {
    MemeResult result(String author, int likes, int buddies) => MemeResult(
      authorId: author,
      entry: const MemeEntry(imageId: 'x'),
      likes: likes,
      buddies: buddies,
    );
    GameState party(
      List<List<MemeResult>> history, {
      MemeScoring scoring = const MemeScoring(),
    }) => GameState(
      players: const {
        'a': Player(id: 'a', name: 'Ada'),
        'b': Player(id: 'b', name: 'Ben'),
      },
      meme: MemeState(
        sets: const [],
        templates: const {},
        history: history,
        scoring: scoring,
      ),
    );
    final award =
        memeAward(
              party([
                [result('a', 3, 0), result('b', 1, 0)],
                [result('b', 2, 1), result('a', 0, 0)],
              ]),
            )!
            as TopMemeAward;
    expect((names(award), award.round, award.likes), ('Ben', 2, 2));
    // A buddy counts as in the points of the party (1.5 likes, or as set):
    // four likes beat two likes with one buddy.
    final close = [
      [result('a', 4, 0), result('b', 2, 1)],
    ];
    expect(names(memeAward(party(close))!), 'Ada');
    expect(
      names(
        memeAward(party(close, scoring: const MemeScoring(buddyLikes: 3)))!,
      ),
      'Ben',
    );
    expect(
      memeAward(
        party([
          [result('a', 0, 2)],
        ], scoring: const MemeScoring(buddyLikes: 0)),
      ),
      isNull,
    );
    expect(memeAward(party([])), isNull);
    expect(memeAward(const GameState()), isNull);
  });

  test('no history, no awards', () {
    const empty = GameState();
    expect(
      quizAwards(empty, SessionReport.fromGame(empty, title: ''), const []),
      isEmpty,
    );
  });
}
