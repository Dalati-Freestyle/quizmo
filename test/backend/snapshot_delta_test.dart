/// Snapshot deltas (#152): clients that ask for them get only the fields of
/// the game that changed and a small change of the roster; older clients keep
/// getting the whole game in every snapshot.
library;

import 'dart:async';
import 'dart:math' as math;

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

  Iterable<Player> snapshotPlayers() => roster().values;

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

  test('the measured clock of a device stays with the host', () async {
    final devices = [
      _Device(hub)..send(const JoinRequest(name: 'Ada', snapshotDeltas: true)),
      _Device(hub)..send(const JoinRequest(name: 'Old')),
      _Device(hub)..send(const WatchRequest(snapshotDeltas: true)),
    ];
    await settle();
    final before = [for (final device in devices) device.frames.length];
    devices.first.send(
      const ClockReport(
        clockOffsetMicros: 5000000,
        roundTripMicros: 40000,
        jitterMicros: 900000,
      ),
    );
    await settle();
    final ada = engine.state.game.players.values.first;
    expect(ada.roundTripMicros, 40000);
    expect(ada.clockUnsure, isTrue);
    // Nobody is woken up for it ...
    expect([for (final device in devices) device.frames.length], before);
    // ... and the next snapshot does not tell.
    engine.add(const StartGameEvent());
    await settle();
    for (final device in devices) {
      final players = device.snapshotPlayers();
      expect(players, hasLength(2));
      expect(players.map((p) => p.isClockSynced), everyElement(isFalse));
      expect(players.map((p) => p.clockUnsure), everyElement(isFalse));
    }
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

  group('a game of its own (#216)', () {
    /// A Meme-Party in which one device takes changes inside of a field, one
    /// (an app before 1.11.0) only whole fields.
    Future<void> party(
      Future<void> Function(
        QuizEngineBloc party,
        List<_Device> devices,
        Future<void> Function(String step) check,
      )
      play,
    ) async {
      final party = QuizEngineBloc(
        random: math.Random(3),
        meme: MemeState.start(
          const MemeFormat(
            sets: [MemeSetRef(id: 'a', versionId: 'v', name: 'A')],
            rounds: 3,
          ),
          [
            for (var i = 0; i < 40; i++)
              MemeImage(
                asset: MediaAsset(
                  id: '$i'.padLeft(64, 'a'),
                  mimeType: 'image/png',
                ),
                name: 'Vorlage $i',
              ),
          ],
        ),
      );
      final partyHub = SocketHub(
        engine: party,
        serverName: 'Test',
        joinLine: false,
      );
      addTearDown(() async {
        await partyHub.close();
        await party.close();
      });
      final devices = <_Device>[];
      for (var i = 0; i < 3; i++) {
        devices.add(
          _Device(partyHub)..send(
            JoinRequest(name: 'P$i', snapshotDeltas: true, partDeltas: i != 1),
          ),
        );
        await settle();
      }
      Future<void> check(String step) async {
        await settle();
        final game = party.publishedGame;
        final guest = guestSnapshotOf(game, title: 'Test');
        for (final (index, id) in game.players.keys.indexed) {
          expect(
            devices[index].game().toJson(),
            game.personalizedFor(guest, id).toJson(),
            reason: '$step, $id',
          );
        }
      }

      await play(party, devices, check);
    }

    Future<void> round(
      QuizEngineBloc party,
      Future<void> Function(String step) check,
      String name,
    ) async {
      final ids = party.state.game.players.keys.toList();
      party.add(const StartMemeRoundEvent());
      await check('$name starts');
      party.add(RerollMemeEvent(ids.first));
      await check('$name reroll');
      for (final id in ids) {
        party.add(
          SubmitMemeEvent(
            playerId: id,
            entry: MemeEntry(
              imageId: party.state.game.meme!.assignments[id]!,
              texts: ['$name von $id'],
            ),
          ),
        );
      }
      await check('$name memes');
      while (party.state.game.meme!.phase == MemePhase.voting) {
        final index = party.state.game.meme!.votingIndex;
        for (final id in ids) {
          party.add(
            RateMemeEvent(
              playerId: id,
              votingIndex: index,
              vote: MemeVote.like,
            ),
          );
          await check('$name, meme $index rated by $id');
        }
        party.add(const NextMemeEvent());
        await check('$name after meme $index');
      }
    }

    test('every device holds exactly its own view, step by step', () async {
      await party((party, devices, check) async {
        await check('lobby');
        await round(party, check, 'Runde 1');
        await round(party, check, 'Runde 2');
        expect(party.state.game.meme!.history, hasLength(2));
      });
    });

    test('a rating carries neither the templates nor the history', () async {
      await party((party, devices, check) async {
        await round(party, check, 'Runde 1');
        party.add(const StartMemeRoundEvent());
        await check('second round');
        final ids = party.state.game.players.keys.toList();
        for (final id in ids) {
          party.add(
            SubmitMemeEvent(
              playerId: id,
              entry: MemeEntry(
                imageId: party.state.game.meme!.assignments[id]!,
                texts: const ['x'],
              ),
            ),
          );
        }
        await check('second memes');
        // Until the second device may rate: nobody rates the own meme.
        while (party.state.game.meme!.currentAuthorId == ids[1]) {
          party.add(const NextMemeEvent());
          await check('next meme');
        }
        final rater = party.state.game.meme!.currentAuthorId == ids[0] ? 2 : 0;
        final before = devices[rater].frames.length;
        final whole = devices[1].frames.length;
        for (final index in [rater, 1]) {
          party.add(
            RateMemeEvent(
              playerId: ids[index],
              votingIndex: party.state.game.meme!.votingIndex,
              vote: MemeVote.like,
            ),
          );
        }
        await check('two ratings');
        expect(devices[rater].frames.length, greaterThan(before));
        final small = ServerMessage.decode(
          devices[rater].frames[before],
        ) as GameSnapshotMessage;
        expect(small.gameDelta!.base, isNotNull);
        expect(small.gameDelta!.parts.keys, ['meme']);
        final meme = small.rawGame!['meme']! as JsonMap;
        expect(meme.keys, contains('votes'));
        expect(meme.keys, isNot(contains('templates')));
        expect(meme.keys, isNot(contains('history')));
        // Apps before 1.11.0 get the field as a whole.
        expect(devices[1].frames.length, greaterThan(whole));
        final old = ServerMessage.decode(
          devices[1].frames[whole],
        ) as GameSnapshotMessage;
        expect(old.gameDelta!.parts, isEmpty);
        expect((old.rawGame!['meme']! as JsonMap).keys, contains('history'));
        expect(
          devices[rater].frames[before].length,
          lessThan(devices[1].frames[whole].length ~/ 3),
        );
      });
    });

    test('after a resync request everything comes once', () async {
      await party((party, devices, check) async {
        party.add(const StartMemeRoundEvent());
        await check('round');
        devices.first.send(const SnapshotResyncRequest());
        await check('resync');
        expect(devices.first.snapshots.last.gameDelta!.base, isNull);
        party.add(RerollMemeEvent(party.state.game.players.keys.first));
        await check('reroll');
        expect(devices.first.snapshots.last.gameDelta!.base, isNotNull);
      });
    });

    test('a delta with parts survives JSON', () {
      const delta = GameDelta(
        revision: 4,
        base: 3,
        parts: {
          'meme': ['gone'],
        },
      );
      final decoded = GameDelta.fromJson(delta.toJson());
      expect(decoded, delta);
      expect(
        decoded.applyTo(
          {
            'round': 1,
            'meme': <String, Object?>{'a': 1, 'gone': 2, 'c': 3},
          },
          {
            'meme': <String, Object?>{'a': 9},
          },
        ),
        {
          'round': 1,
          'meme': {'a': 9, 'c': 3},
        },
      );
    });
  });
}
