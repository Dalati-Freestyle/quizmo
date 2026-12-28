/// Jokers "Zusatzzeit" and "Publikumsjoker" (quiz schema 25, #95).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/quiz_import_export.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/simulation/simulation_clock.dart';

const mc = MultipleChoiceQuestion(
  id: 'q',
  prompt: 'Pick',
  options: [
    AnswerOption(id: 'a', label: 'Paris'),
    AnswerOption(id: 'b', label: 'Bern'),
  ],
  correctOptionId: 'b',
  timeLimit: Duration(seconds: 10),
);

const teams = {
  'a': Team(id: 'a', name: 'A'),
  'b': Team(id: 'b', name: 'B'),
  'c': Team(id: 'c', name: 'C'),
};

void main() {
  late QuizEngineBloc engine;
  late SimulationClock clock;
  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  MultipleChoiceAnswer pick(String player, String option) =>
      MultipleChoiceAnswer(
        playerId: player,
        questionId: 'q',
        clientTimestampMicros: clock.nowMicros,
        clockOffsetMicros: 0,
        optionId: option,
      );

  setUp(() async {
    clock = SimulationClock();
    engine = QuizEngineBloc(
      questionBank: const [mc],
      teams: teams,
      mode: const TeamMode(),
      jokers: const [ExtraTimeJoker(seconds: 5), AudienceJoker()],
      now: () => clock.nowMicros,
      createTimer: clock.schedule,
    );
    await send(const StartGameEvent());
    for (final (id, team) in [('p1', 'a'), ('p2', 'b'), ('p3', 'c')]) {
      await send(PlayerJoinedEvent(Player(id: id, name: id, teamId: team)));
    }
    await send(const StartRoundEvent('q'));
  });
  tearDown(() => engine.close());

  test('extra time keeps the round open for the playing team only', () async {
    await send(const UseJokerEvent(jokerId: 'extraTime', playerId: 'p1'));
    expect(
      engine.state.game.jokers!.extraTimeFor('a'),
      const Duration(seconds: 5),
    );
    await clock.advance(const Duration(seconds: 12));
    expect(engine.state.game.round.status, RoundStatus.acceptingAnswers);
    await send(SubmitAnswerEvent(pick('p2', 'b')));
    expect(engine.state.game.round.answers.containsKey('p2'), isFalse);
    await send(SubmitAnswerEvent(pick('p1', 'b')));
    expect(engine.state.game.round.answers.containsKey('p1'), isTrue);
    await clock.advance(const Duration(seconds: 4));
    expect(engine.state.game.round.status, isNot(RoundStatus.acceptingAnswers));
  });

  test('extra time of the picking team does not extend the steal', () async {
    await engine.close();
    engine = QuizEngineBloc(
      questionBank: const [mc],
      teams: teams,
      mode: const TeamMode(),
      jeopardyBoard: const JeopardyBoard(
        rowPoints: [100],
        categories: [
          JeopardyCategory(
            name: 'Cities',
            cells: [JeopardyCell(questionId: 'q')],
          ),
        ],
      ),
      jokers: const [ExtraTimeJoker(seconds: 30)],
      now: () => clock.nowMicros,
      createTimer: clock.schedule,
    );
    await send(const StartGameEvent());
    for (final (id, team) in [('p1', 'a'), ('p2', 'b'), ('p3', 'c')]) {
      await send(PlayerJoinedEvent(Player(id: id, name: id, teamId: team)));
    }
    await send(const SetJeopardyTurnEvent('a'));
    await send(const SelectJeopardyCellEvent('q'));
    await send(const UseJokerEvent(jokerId: 'extraTime', playerId: 'p1'));
    expect(engine.state.game.roundExtraTime, const Duration(seconds: 30));
    await send(const RevealRoundEvent());
    await clock.advance(const Duration(seconds: 1));
    expect(engine.state.game.jeopardy!.isStealRound, isTrue);
    expect(engine.state.game.round.status, RoundStatus.acceptingAnswers);
    expect(engine.state.game.roundExtraTime, Duration.zero);
    await clock.advance(const Duration(seconds: 12));
    expect(engine.state.game.round.status, RoundStatus.locked);
  });

  test(
    'the audience shows the others answers to the playing team only',
    () async {
      await send(SubmitAnswerEvent(pick('p2', 'a')));
      await send(SubmitAnswerEvent(pick('p3', 'b')));
      await send(const UseJokerEvent(jokerId: 'audience', playerId: 'p1'));
      final game = engine.state.game;
      expect(game.jokers!.audienceFor('a'), {'Paris': 1, 'Bern': 1});
      final guest = game.redactedForPlayers();
      expect(guest.jokers!.audienceFor('a'), isNull);
      expect(
        game.personalizedFor(guest, 'p1').jokers!.audienceFor('a'),
        isNotNull,
      );
      expect(
        game.personalizedFor(guest, 'p2').jokers!.audienceFor('a'),
        isNull,
      );
    },
  );

  test('schema 25', () {
    Map<String, Object?> file(int version) => {
      'schemaVersion': version,
      'id': 'quiz',
      'name': 'J',
      'description': 'd',
      'category': 'c',
      'createdAtMicros': 1,
      'updatedAtMicros': 1,
      'questions': [mc.toJson()],
      'teams': const [],
      'jokers': [const ExtraTimeJoker().toJson()],
    };
    expect(parseQuizImport(jsonEncode(file(25))).jokers, [
      const ExtraTimeJoker(),
    ]);
    expect(() => parseQuizImport(jsonEncode(file(24))), throwsA(anything));
  });
}
