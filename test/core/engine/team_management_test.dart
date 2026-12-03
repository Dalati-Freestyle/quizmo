import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

void main() {
  Future<void> flush(QuizEngineBloc engine) async {
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'creating a team joins its creator and reset keeps team and chip balance',
    () async {
      final engine = QuizEngineBloc(
        teams: const {'old': Team(id: 'old', name: 'Old')},
        pokerStartingChips: 100,
      );
      addTearDown(engine.close);
      engine.add(
        const PlayerJoinedEvent(
          Player(id: 'p', name: 'Ada', teamId: 'new'),
          createdTeam: Team(id: 'new', name: 'New'),
        ),
      );
      await flush(engine);
      expect(engine.state.game.players['p']?.teamId, 'new');
      expect(engine.state.game.poker!.chips['new'], 100);
      engine.add(const RenameTeamEvent(playerId: 'p', name: ' Renamed '));
      await flush(engine);
      engine.add(const ResetGameEvent());
      await flush(engine);
      expect(engine.state.game.teams['new']?.name, 'Renamed');
      expect(engine.state.game.poker!.chips['new'], 100);
    },
  );

  test('every member may rename their own team; solo and disconnected players cannot', () async {
    var now = 0;
    final engine = QuizEngineBloc(
      teams: const {
        'a': Team(id: 'a', name: 'A', colorValue: 42),
        'b': Team(id: 'b', name: 'B'),
      },
      now: () => now,
    );
    addTearDown(engine.close);
    for (final player in const [
      Player(id: 'p1', name: 'One', teamId: 'a'),
      Player(id: 'p2', name: 'Two', teamId: 'a'),
      Player(id: 'solo', name: 'Solo'),
    ]) {
      engine.add(PlayerJoinedEvent(player));
    }
    await flush(engine);
    for (final id in ['p1', 'p2']) {
      engine.add(RenameTeamEvent(playerId: id, name: id));
      await flush(engine);
      expect(engine.state.game.teams['a']?.name, id);
      now += GameState.teamRenameInterval.inMicroseconds;
    }
    engine.add(const RenameTeamEvent(playerId: 'solo', name: 'Bad'));
    engine.add(const RenameTeamEvent(playerId: 'p1', name: '   '));
    engine.add(const PlayerLeftEvent('p1'));
    await flush(engine);
    engine.add(const RenameTeamEvent(playerId: 'p1', name: 'Bad'));
    await flush(engine);
    expect(
      engine.state.game.teams['a'],
      const Team(id: 'a', name: 'p2', colorValue: 42),
    );
    expect(engine.state.game.teams['b']?.name, 'B');
  });

  group('team renames (#78)', () {
    late int now;
    late QuizEngineBloc engine;
    setUp(() async {
      now = 1000000;
      engine = QuizEngineBloc(
        teams: const {'a': Team(id: 'a', name: 'A')},
        questionBank: const [TrueFalseQuestion(id: 'q', prompt: '?')],
        now: () => now,
      );
      engine.add(
        const PlayerJoinedEvent(Player(id: 'p', name: 'P', teamId: 'a')),
      );
      await flush(engine);
    });
    tearDown(() => engine.close());

    Future<void> rename(String name) async {
      engine.add(RenameTeamEvent(playerId: 'p', name: name));
      await flush(engine);
    }

    test('names are cleaned, logged and announced to the host', () async {
      await rename('  Die\u202E   Füchse\u200B ');
      final game = engine.state.game;
      expect(game.teams['a']?.name, 'Die Füchse');
      expect(engine.state.notice, 'Team „A“ heißt jetzt „Die Füchse“.');
      expect(game.rosterLog.single.before, 'A');
      expect(game.rosterLog.single.after, 'Die Füchse');
      expect(game.rosterLog.single.byHost, isFalse);
      // The log is host-only until the protocol at the end.
      expect(game.redactedForPlayers().rosterLog, isEmpty);
      expect(GameState.fromJson(game.toJson()).rosterLog, game.rosterLog);
    });

    test('wide or overlong names are ignored', () async {
      await rename('\uFDFD');
      await rename('x' * 41);
      expect(engine.state.game.teams['a']?.name, 'A');
      expect(engine.state.game.rosterLog, isEmpty);
    });

    test('at most one rename every 30 seconds', () async {
      await rename('B');
      now += 29 * 1000000;
      await rename('C');
      expect(engine.state.game.teams['a']?.name, 'B');
      expect(
        engine.state.game.teamRenameBlock('a', now),
        TeamRenameBlock.tooSoon,
      );
      now += 1000000;
      await rename('C');
      expect(engine.state.game.teams['a']?.name, 'C');
    });

    test('no rename while answers are open', () async {
      engine.add(const StartGameEvent());
      engine.add(const StartRoundEvent('q'));
      await flush(engine);
      await rename('B');
      expect(engine.state.game.teams['a']?.name, 'A');
      expect(
        engine.state.game.teamRenameBlock('a', now),
        TeamRenameBlock.answersOpen,
      );
    });

    test('the host can switch renaming and team creation off', () async {
      expect(engine.state.game.allowTeamRename, isTrue);
      expect(engine.state.game.allowTeamCreation, isTrue);
      engine.add(const SetTeamPolicyEvent(allowTeamRename: false));
      await flush(engine);
      await rename('B');
      expect(engine.state.game.teams['a']?.name, 'A');
      expect(
        engine.state.game.teamRenameBlock('a', now),
        TeamRenameBlock.disabled,
      );
      engine.add(const SetTeamPolicyEvent(allowTeamCreation: false));
      await flush(engine);
      final game = engine.state.game;
      expect(game.allowTeamCreation, isFalse);
      // Both settings survive a recovery and reach the players.
      final restored = GameState.fromJson(game.toJson());
      expect(restored.allowTeamRename, isFalse);
      expect(restored.allowTeamCreation, isFalse);
      expect(game.redactedForPlayers().allowTeamRename, isFalse);
      // Saves of older versions keep both on.
      final old = GameState.fromJson(const GameState().toJson());
      expect(old.allowTeamRename && old.allowTeamCreation, isTrue);
    });
  });

  test('joining an unknown team leaves the roster untouched', () async {
    final engine = QuizEngineBloc();
    addTearDown(engine.close);
    engine.add(
      const PlayerJoinedEvent(Player(id: 'p', name: 'Ada', teamId: 'missing')),
    );
    await flush(engine);
    expect(engine.state.game.players, isEmpty);
  });
}
