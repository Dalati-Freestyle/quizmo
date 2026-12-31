import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

const _map = LocationQuestion(
  id: 'map',
  prompt: 'Where?',
  target: GeoPoint(52.5, 13.4),
);
const _tf = TrueFalseQuestion(id: 'tf', prompt: 'True?', correctAnswer: true);

const _board = JeopardyBoard(
  rowPoints: [100, 200],
  categories: [
    JeopardyCategory(
      name: 'Test',
      cells: [
        JeopardyCell(questionId: 'tf'),
        JeopardyCell(questionId: 'map'),
      ],
    ),
  ],
);

void main() {
  late QuizEngineBloc engine;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  GameState game() => engine.state.game;

  Future<void> join(String id, {String? team, bool founds = false}) => send(
    PlayerJoinedEvent(
      Player(id: id, name: id, teamId: team),
      createdTeam: founds ? Team(id: team!, name: team) : null,
    ),
  );

  Future<void> answer(String id, String question, {bool value = true}) => send(
    SubmitAnswerEvent(
      TrueFalseAnswer(
        playerId: id,
        questionId: question,
        clientTimestampMicros: 1000000,
        clockOffsetMicros: 0,
        value: value,
      ),
    ),
  );

  Future<void> reveal() async {
    if (game().round.status != RoundStatus.revealed) {
      await send(const RevealRoundEvent());
    }
  }

  setUp(() {
    engine = QuizEngineBloc(
      questionBank: const [_tf, _map],
      jeopardyBoard: _board,
      now: () => 1000000,
    );
    addTearDown(engine.close);
  });

  test(
    'teams made in the lobby of a quiz without teams count as teams',
    () async {
      await join('bent', team: 'Bentno', founds: true);
      await join('christoph', team: 'Bentno');
      await join('lolo');
      expect(game().mode, isA<SoloMode>(), reason: 'lolo plays alone');
      expect(game().participantIds, contains(game().jeopardy!.currentTeamId));

      await send(const CreateTeamEvent('Solo', teamId: 'Solo'));
      await send(const AssignTeamEvent(playerId: 'lolo', teamId: 'Solo'));
      expect(game().mode, isA<TeamMode>());
      expect(game().participantIds, ['Bentno', 'Solo']);
      expect(game().jeopardy!.currentTeamId, 'Bentno');
      await send(const StartGameEvent());
    expect(game().mayPickQuestion('christoph'), isTrue);
    },
  );

  test(
    'somebody alone before the start brings the solo scoring back',
    () async {
      await join('bent', team: 'Bentno', founds: true);
      expect(game().mode, isA<TeamMode>());
      await join('lolo');
      expect(game().mode, isA<SoloMode>());
      expect(game().jeopardy!.currentTeamId, 'bent');
    },
  );

  test('teams made in a running game count after the open question', () async {
    await join('bent');
    await join('lolo');
    await send(const StartGameEvent());
    await send(const SelectJeopardyCellEvent('tf'));
    await send(const CreateTeamEvent('A', teamId: 'A'));
    await send(const CreateTeamEvent('B', teamId: 'B'));
    await send(const AssignTeamEvent(playerId: 'bent', teamId: 'A'));
    await send(const AssignTeamEvent(playerId: 'lolo', teamId: 'B'));
    expect(game().mode, isA<SoloMode>(), reason: 'the question is open');
    await answer('bent', 'tf');
    await reveal();
    expect(game().round.status, RoundStatus.revealed);
    expect(game().mode, isA<TeamMode>());
    expect(game().teamScores['A'], 100);
    expect(game().participantIds, contains(game().jeopardy!.currentTeamId));

    await join('late');
    expect(game().mode, isA<TeamMode>(), reason: 'nobody breaks up the teams');
  });

  test('the choice of the host stays', () async {
    await send(const ChangeGameModeEvent(SoloMode()));
    await join('bent', team: 'Bentno', founds: true);
    expect(game().mode, isA<SoloMode>());
  });

  test('the host lets everybody answer in a running game', () async {
    await join('bent', team: 'A', founds: true);
    await join('lolo', team: 'B', founds: true);
    await send(const StartGameEvent());
    await send(const SelectJeopardyCellEvent('tf'));
    await send(const SetBoardAnswerersEvent(BoardAnswerers.everybody));
    expect(['bent', 'lolo'].where(game().mayAnswerQuestion), [
      'bent',
    ], reason: 'the question on stage keeps its rule');
    await answer('bent', 'tf');
    await reveal();
    await send(const SelectJeopardyCellEvent('map'));
    expect(game().round.question!.id, 'map');
    expect(['bent', 'lolo'].every(game().mayAnswerQuestion), isTrue);

    final guests = GameState.fromJson(game().redactedForPlayers().toJson());
    expect(guests.mayAnswerQuestion('lolo'), isTrue);
    expect(
      JeopardyState.fromJson(game().jeopardy!.toJson()).answerers,
      BoardAnswerers.everybody,
    );
    expect(game().jeopardy!.board, _board, reason: 'the quiz stays as it is');

    await send(const ResetGameEvent());
    expect(game().jeopardy!.answerers, BoardAnswerers.everybody);
  });
}
