/// Meme-Party with fixed sets of the host's server (#116, #228): for guests
/// they are sets like any other, which they lack unless the host sends the
/// pictures.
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

  test('without the sets a device plays only while the host sends', () async {
    await start(const [_local, _server]);
    await send(const ReportMemeSetsEvent(playerId: 'p1', available: []));
    await send(const ReportMemeSetsEvent(playerId: 'p2', available: [_local]));
    await send(
      const ReportMemeSetsEvent(
        playerId: 'p3',
        available: [
          _local,
          MemeSetRef(id: 'big', versionId: 's1', name: 'Kiste'),
        ],
      ),
    );
    expect(meme().missingSets['p1'], ['mine', 'big']);
    expect(meme().missingSets['p2'], ['big']);
    expect(meme().missingSets['p3'], isEmpty);
    await send(const SetMemeStreamingEvent(true));
    await send(const StartMemeRoundEvent());
    expect(meme().assignments.keys, unorderedEquals(['p1', 'p2', 'p3']));
  });

  test('not dealt in while nothing is sent', () async {
    await start(const [_server]);
    await send(const ReportMemeSetsEvent(playerId: 'p1', available: []));
    await send(const ReportMemeSetsEvent(playerId: 'p2', available: [_server]));
    await send(const StartMemeRoundEvent());
    expect(meme().assignments.keys, isNot(contains('p1')));
    expect(meme().assignments.keys, contains('p2'));
  });

  test('guests do not learn where the host has its sets', () async {
    await start(const [_local, _server]);
    await send(const SetMemeStreamingEvent(true));
    await send(const StartMemeRoundEvent());
    expect(meme().serverSetIds, {'big'});
    final tv = guestSnapshotOf(engine.state.game, title: 'Quizmo').meme!;
    expect(tv.serverSetIds, isEmpty);
    expect(tv.sets, [_local, _server]);
    expect(tv.templates, isEmpty);
    final p2 = meme().personalizedFor('p2');
    expect(p2.serverSetIds, isEmpty);
    expect(p2.templates.keys, contains(meme().assignments['p2']));
    // A recovered party of the host still knows.
    final saved = MemeState.fromJson(
      jsonDecode(jsonEncode(meme().toJson())) as JsonMap,
    );
    expect(saved.serverSetIds, {'big'});
    expect(saved.localSets, [_local]);
  });

  test('a set of the server may have a download link', () async {
    await start(const [_server]);
    await send(
      const SetMemeDownloadLinkEvent('https://example.com/a.zip', setId: 'big'),
    );
    expect(meme().downloadLinks['big'], 'https://example.com/a.zip');
  });

  test('a reset keeps the server sets', () async {
    await start(const [_server]);
    await send(const StartMemeRoundEvent());
    expect(meme().reset().serverSetIds, {'big'});
  });
}
