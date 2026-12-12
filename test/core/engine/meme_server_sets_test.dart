/// Meme-Party with sets on the server (#116): nobody can miss a server set,
/// a local set of the same party still has to be on the device, and guests
/// learn which sets are server sets.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

import '../../support/manual_timers.dart';

MemeImage _template(String id) => MemeImage(
  asset: MediaAsset(id: id.padRight(64, '0'), mimeType: 'image/png'),
);

const _local = MemeSetRef(id: 'mine', versionId: 'm1', name: 'Meine');
const _server = MemeSetRef(id: 'big', versionId: 's1', name: 'Kiste');

void main() {
  late QuizEngineBloc engine;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  MemeState meme() => engine.state.game.meme!;

  Future<void> start(List<MemeSetRef> sets) async {
    final timers = ManualTimers();
    engine = QuizEngineBloc(
      meme: MemeState.start(
        MemeFormat(sets: sets, rounds: 2, writeSeconds: 60),
        [for (var i = 0; i < 6; i++) _template('a$i')],
        serverSets: const [_server],
      ),
      random: math.Random(4),
      now: () => timers.nowMicros,
      createTimer: timers.create,
    );
    addTearDown(engine.close);
    for (var i = 1; i <= 3; i++) {
      await send(PlayerJoinedEvent(Player(id: 'p$i', name: 'P$i')));
    }
  }

  test('a device without any set plays a party of server sets', () async {
    await start(const [_server]);
    expect(meme().serverSetIds, {'big'});
    // The player's device holds nothing; p2 never reports; p3 happens to
    // have an old copy of the set.
    await send(const ReportMemeSetsEvent(playerId: 'p1', available: []));
    await send(
      const ReportMemeSetsEvent(
        playerId: 'p3',
        available: [MemeSetRef(id: 'big', versionId: 'old', name: 'Kiste')],
      ),
    );
    expect(meme().missingSets['p1'], isEmpty);
    expect(meme().missingSets['p3'], isEmpty);
    await send(const StartMemeRoundEvent());
    expect(meme().phase, MemePhase.writing);
    expect(meme().assignments.keys, unorderedEquals(['p1', 'p2', 'p3']));
  });

  test('a mixed party still needs its local set on the device', () async {
    await start(const [_local, _server]);
    await send(const ReportMemeSetsEvent(playerId: 'p1', available: []));
    await send(const ReportMemeSetsEvent(playerId: 'p2', available: [_local]));
    await send(
      const ReportMemeSetsEvent(
        playerId: 'p3',
        available: [MemeSetRef(id: 'mine', versionId: 'other', name: 'Meine')],
      ),
    );
    // Only the local set is ever missing, never the server set.
    expect(meme().missingSets['p1'], ['mine']);
    expect(meme().missingSets['p2'], isEmpty);
    expect(meme().missingSets['p3'], ['mine']);
    await send(const StartMemeRoundEvent());
    expect(meme().assignments.keys, ['p2']);

    // The set arrives on p1's device: dealt in from the next round.
    await send(const ReportMemeSetsEvent(playerId: 'p1', available: [_local]));
    expect(meme().missingSets['p1'], isEmpty);
  });

  test('guests learn which sets are on the server, and no more templates '
      'than before', () async {
    await start(const [_local, _server]);
    await send(const ReportMemeSetsEvent(playerId: 'p1', available: []));
    await send(const StartMemeRoundEvent());

    final tv = guestSnapshotOf(engine.state.game, title: 'Quizmo').meme!;
    expect(tv.serverSetIds, {'big'});
    expect(tv.sets, [_local, _server]);
    // While writing a TV knows no template at all.
    expect(tv.templates, isEmpty);

    final p2 = engine.state.game.meme!.personalizedFor('p2');
    expect(p2.serverSetIds, {'big'});
    // A player knows the own template only: that is the one picture the
    // device may ask the server for.
    expect(p2.templates.keys, [meme().assignments['p2']]);
    // Not dealt in: nothing to fetch, but the missing local set is named.
    final p1 = engine.state.game.meme!.personalizedFor('p1');
    expect(p1.templates, isEmpty);
    expect(p1.missingSets['p1'], ['mine']);

    // The mark survives the wire.
    final wire = MemeState.fromJson(
      jsonDecode(jsonEncode(p2.toJson())) as JsonMap,
    );
    expect(wire.serverSetIds, {'big'});
    expect(wire.localSets, [_local]);
  });

  test('a reset keeps the server sets', () async {
    await start(const [_server]);
    await send(const StartMemeRoundEvent());
    expect(meme().reset().serverSetIds, {'big'});
  });
}
