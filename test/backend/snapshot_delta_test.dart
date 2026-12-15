/// Snapshot deltas (#152): clients that ask for them get only the fields of
/// the game that changed and a small change of the roster; older clients keep
/// getting the whole game in every snapshot.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/handlers/socket_handlers.dart';
import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/protocol/messages.dart';

/// One device attached to the hub, without a real socket.
final class _Device {
  _Device(SocketHub hub) {
    hub.attach(
      stream: _input.stream,
      send: frames.add,
      close: () async => _input.close(),
    );
  }

  final _input = StreamController<dynamic>();
  final frames = <String>[];

  void send(ClientMessage message) => _input.add(message.encode());

  List<GameSnapshotMessage> get snapshots => [
    for (final frame in frames)
      if (ServerMessage.decode(frame) case final GameSnapshotMessage s) s,
  ];

  /// The roster as a client holds it after applying every delta.
  Map<String, Player> roster() {
    var roster = <String, Player>{};
    for (final snapshot in snapshots) {
      roster = snapshot.roster?.applyTo(roster) ?? snapshot.game.players;
    }
    return roster;
  }

  /// The game as a client holds it after merging every delta.
  GameState game() {
    JsonMap held = const {};
    var game = const GameState();
    for (final snapshot in snapshots) {
      final delta = snapshot.gameDelta;
      if (delta == null) {
        game = snapshot.game;
        continue;
      }
      held = delta.applyTo(held, snapshot.rawGame!);
      game = GameState.fromJson(held);
    }
    return game.copyWith(players: roster());
  }
}

void main() {
  late QuizEngineBloc engine;
  late SocketHub hub;

  setUp(() {
    engine = QuizEngineBloc(
      questionBank: const [
        TrueFalseQuestion(id: 'q', prompt: 'True?', correctAnswer: true),
      ],
    );
    hub = SocketHub(engine: engine, serverName: 'Test', joinLine: false);
  });
  tearDown(() async {
    await hub.close();
    await engine.close();
  });

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
  }

  test('a delta client gets the roster once, then only changes', () async {
    final first = _Device(hub)
      ..send(const JoinRequest(name: 'Ada', snapshotDeltas: true));
    await settle();
    expect(first.snapshots, isNotEmpty);
    final initial = first.snapshots.last;
    expect(initial.game.players, isEmpty);
    expect(initial.roster, isNotNull);
    expect(first.roster().values.map((p) => p.name), ['Ada']);

    final before = first.snapshots.length;
    final second = _Device(hub)
      ..send(const JoinRequest(name: 'Bob', snapshotDeltas: true));
    await settle();
    final changes = first.snapshots.skip(before).toList();
    expect(changes, isNotEmpty);
    // Every change starts from the revision the device holds and carries
    // only Bob, never the whole roster again.
    for (final snapshot in changes) {
      expect(snapshot.roster!.isFull, isFalse);
      expect(snapshot.roster!.upsert.map((p) => p.name), everyElement('Bob'));
    }
    expect(first.roster().values.map((p) => p.name).toSet(), {'Ada', 'Bob'});
    expect(second.roster().values.map((p) => p.name).toSet(), {'Ada', 'Bob'});
    expect(first.roster(), engine.publishedGame.players);
  });

  test('an older client keeps getting the whole roster', () async {
    final old = _Device(hub)..send(const JoinRequest(name: 'Old'));
    final next = _Device(hub)
      ..send(const JoinRequest(name: 'New', snapshotDeltas: true));
    await settle();
    final last = old.snapshots.last;
    expect(last.roster, isNull);
    expect(last.game.players.values.map((p) => p.name).toSet(), {'Old', 'New'});
    expect(next.roster().length, 2);
  });

  test('a removed player is removed from the roster', () async {
    final watcher = _Device(hub)
      ..send(const WatchRequest(snapshotDeltas: true));
    _Device(hub).send(const JoinRequest(name: 'Gone', snapshotDeltas: true));
    await settle();
    expect(watcher.roster().values.map((p) => p.name), ['Gone']);
    final id = engine.publishedGame.players.keys.single;
    engine.add(KickPlayerEvent(id));
    await settle();
    expect(watcher.roster(), isEmpty);
    expect(watcher.snapshots.last.roster!.remove, [id]);
  });

  test('a resync request brings the whole roster', () async {
    final device = _Device(hub)
      ..send(const JoinRequest(name: 'Ada', snapshotDeltas: true));
    await settle();
    device.send(const SnapshotResyncRequest());
    await settle();
    final last = device.snapshots.last.roster!;
    expect(last.isFull, isTrue);
    expect(last.upsert.map((p) => p.name), ['Ada']);
  });

  group('RosterDelta', () {
    const ada = Player(id: 'a', name: 'Ada');
    const bob = Player(id: 'b', name: 'Bob');

    test('survives JSON and applies to a roster', () {
      const delta = RosterDelta(
        revision: 3,
        base: 2,
        upsert: [bob],
        remove: ['a'],
      );
      final decoded = RosterDelta.fromJson(delta.toJson());
      expect(decoded, delta);
      expect(decoded.applyTo({'a': ada}), {'b': bob});
    });

    test('a full delta replaces the roster', () {
      const full = RosterDelta(revision: 1, upsert: [bob]);
      expect(full.applyTo({'a': ada}), {'b': bob});
    });

    test('requests without the flag stay as before', () {
      expect(
        (ClientMessage.decode(
          '{"type":"join","name":"x",'
          '"clockOffsetMicros":0,"roundTripMicros":0}',
        ) as JoinRequest).snapshotDeltas,
        isFalse,
      );
      expect(
        (ClientMessage.decode(
          const WatchRequest(snapshotDeltas: true).encode(),
        ) as WatchRequest).snapshotDeltas,
        isTrue,
      );
    });
  });

  test('a delta client gets only the changed fields', () async {
    final device = _Device(hub)
      ..send(const JoinRequest(name: 'Ada', snapshotDeltas: true));
    await settle();
    final first = device.snapshots.firstWhere(
      (snapshot) => snapshot.gameDelta?.base == null,
    );
    expect(first.gameDelta, isNotNull);
    final before = device.snapshots.length;
    engine
      ..add(const StartGameEvent())
      ..add(const StartRoundEvent('q'));
    await settle();
    final changes = device.snapshots.skip(before).toList();
    expect(changes, isNotEmpty);
    for (final snapshot in changes) {
      expect(snapshot.gameDelta!.base, isNotNull);
      // Never the whole game again: the fields that did not change stay
      // with the device.
      expect(snapshot.rawGame!.keys, isNot(contains('questionBank')));
      expect(snapshot.rawGame!.length, lessThan(first.rawGame!.length));
    }
    final held = device.game();
    final expected = guestSnapshotOf(engine.publishedGame, title: 'Test');
    expect(held.round.question?.id, 'q');
    expect(held.toJson(), expected.toJson());
  });

  test('a field that disappears is removed on the device', () async {
    final device = _Device(hub)
      ..send(const JoinRequest(name: 'Ada', snapshotDeltas: true));
    engine.add(const StartGameEvent());
    await settle();
    engine.add(const StartRoundEvent('q'));
    await settle();
    engine.add(const CloseRoundEvent());
    await settle();
    final expected = guestSnapshotOf(engine.publishedGame, title: 'Test');
    expect(device.game().toJson(), expected.toJson());
  });

  test('many rounds: the merged game always equals the guest game', () async {
    final rounds = QuizEngineBloc(
      questionBank: [
        for (var q = 0; q < 8; q++)
          MultipleChoiceQuestion(
            id: 'q$q',
            prompt: 'Q$q',
            options: const [
              AnswerOption(id: 'a', label: 'A'),
              AnswerOption(id: 'b', label: 'B'),
            ],
            correctOptionId: 'a',
          ),
      ],
    );
    final roundsHub = SocketHub(
      engine: rounds,
      serverName: 'Test',
      joinLine: false,
    );
    addTearDown(() async {
      await roundsHub.close();
      await rounds.close();
    });
    final devices = <_Device>[];
    for (var i = 0; i < 3; i++) {
      devices.add(
        _Device(roundsHub)
          ..send(JoinRequest(name: 'P$i', snapshotDeltas: true)),
      );
      await settle();
    }
    rounds.add(const StartGameEvent());
    await settle();
    Future<void> check(String step) async {
      await settle();
      final expected = guestSnapshotOf(
        rounds.publishedGame,
        title: 'Test',
      ).toJson();
      for (final device in devices) {
        expect(device.game().toJson(), expected, reason: step);
      }
    }

    final ids = rounds.publishedGame.players.keys.toList();
    for (var q = 0; q < 8; q++) {
      rounds.add(StartRoundEvent('q$q'));
      await check('start q$q');
      for (final id in ids) {
        rounds.add(
          SubmitAnswerEvent(
            MultipleChoiceAnswer(
              playerId: id,
              questionId: 'q$q',
              clientTimestampMicros: DateTime.now().microsecondsSinceEpoch,
              clockOffsetMicros: 0,
              optionId: 'a',
            ),
          ),
        );
      }
      await check('answers q$q');
      rounds.add(const RevealRoundEvent());
      await check('reveal q$q');
      rounds.add(const CloseRoundEvent());
      await check('close q$q');
    }
  });
}
