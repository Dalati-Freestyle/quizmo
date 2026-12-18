/// Meme pictures from the LAN host (experimental, #211): while the host
/// streams, every player is dealt in and the next round's templates (own one
/// and reroll candidates) are drawn ahead, so a device without the sets can
/// load them before they are needed. Without the switch nothing changes.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

MemeImage _template(String id) => MemeImage(
  asset: MediaAsset(id: id.padLeft(64, 'a'), mimeType: 'image/png'),
);

const _a = MemeSetRef(id: 'a', versionId: 'v', name: 'A');

void main() {
  late QuizEngineBloc engine;
  MemeState meme() => engine.state.game.meme!;
  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  Future<void> start({int rerolls = 5, int templates = 40}) async {
    engine = QuizEngineBloc(
      random: math.Random(7),
      meme: MemeState.start(
        MemeFormat(sets: const [_a], rerolls: rerolls, rounds: 3),
        [for (var i = 0; i < templates; i++) _template('$i')],
      ),
    );
    for (final id in ['p1', 'p2', 'p3']) {
      await send(PlayerJoinedEvent(Player(id: id, name: id)));
    }
  }

  tearDown(() => engine.close());

  test('without the switch nothing is drawn ahead', () async {
    await start();
    expect(meme().streamed, isFalse);
    expect(meme().upcoming, isEmpty);
    await send(const StartMemeRoundEvent());
    expect(meme().rerollQueue, isEmpty);
    expect(meme().personalizedFor('p1').prefetch, isEmpty);
  });

  test('a player without the sets is dealt in only while streaming', () async {
    await start();
    await send(const ReportMemeSetsEvent(playerId: 'p3', available: []));
    await send(const StartMemeRoundEvent());
    expect(meme().assignments.keys, isNot(contains('p3')));

    await engine.close();
    await start();
    await send(const ReportMemeSetsEvent(playerId: 'p3', available: []));
    await send(const SetMemeStreamingEvent(true));
    await send(const StartMemeRoundEvent());
    expect(meme().assignments.keys, contains('p3'));
  });

  test('the lobby draws template and candidates of round one', () async {
    await start(rerolls: 5);
    await send(const SetMemeStreamingEvent(true));
    final upcoming = meme().upcoming;
    expect(upcoming.keys, unorderedEquals(['p1', 'p2', 'p3']));
    for (final queue in upcoming.values) {
      expect(queue, hasLength(6));
      expect(queue.toSet(), hasLength(6));
    }
    // Nobody starts with another player's template.
    expect(upcoming.values.map((q) => q.first).toSet(), hasLength(3));
    // The device of p1 learns its own next template and three candidates.
    final view = meme().personalizedFor('p1');
    expect(view.prefetch, upcoming['p1']!.take(4).toList());
    for (final id in view.prefetch) {
      expect(view.templates, contains(id));
    }
    // Only its own: never the queues of others, never to guests.
    expect(view.upcoming, isEmpty);
    expect(view.rerollQueue, isEmpty);
    expect(meme().forGuests().prefetch, isEmpty);
    expect(meme().forGuests().upcoming, isEmpty);
    expect(meme().forGuests().streamed, isTrue);
  });

  test('round and rerolls take what the device loaded ahead', () async {
    await start(rerolls: 5);
    await send(const SetMemeStreamingEvent(true));
    final queue = meme().upcoming['p1']!;
    await send(const StartMemeRoundEvent());
    expect(meme().assignments['p1'], queue.first);
    expect(meme().upcoming, isEmpty);
    expect(meme().personalizedFor('p1').prefetch.first, queue.first);
    await send(const RerollMemeEvent('p1'));
    expect(meme().assignments['p1'], queue[1]);
    await send(const RerollMemeEvent('p1'));
    expect(meme().assignments['p1'], queue[2]);
    // The candidates are counted as shown only once they are shown.
    expect(meme().shownCounts['p1']!.keys.toSet(), queue.take(3).toSet());
  });

  test('the queue is topped up while rerolls are left', () async {
    await start(rerolls: 40);
    await send(const SetMemeStreamingEvent(true));
    await send(const StartMemeRoundEvent());
    final seen = <String>{meme().assignments['p1']!};
    for (var i = 0; i < 20; i++) {
      await send(const RerollMemeEvent('p1'));
      final now = meme().assignments['p1']!;
      expect(
        now,
        isNot(anyOf(meme().assignments['p2'], meme().assignments['p3'])),
      );
      seen.add(now);
      expect(
        meme().personalizedFor('p1').prefetch.length,
        greaterThanOrEqualTo(2),
      );
    }
    expect(meme().rerollsUsed['p1'], 20);
    expect(seen.length, greaterThan(15));
  });

  test('the vote loads the next memes and the next round ahead', () async {
    await start(rerolls: 2);
    await send(const SetMemeStreamingEvent(true));
    await send(const StartMemeRoundEvent());
    for (final id in ['p1', 'p2', 'p3']) {
      await send(
        SubmitMemeEvent(
          playerId: id,
          entry: MemeEntry(
            imageId: meme().assignments[id]!,
            texts: const ['x'],
          ),
        ),
      );
    }
    if (meme().phase == MemePhase.writing) {
      await send(const CloseMemeWritingEvent());
    }
    expect(meme().phase, MemePhase.voting);
    // Round two is drawn while the vote runs.
    expect(meme().upcoming.keys, hasLength(3));
    final view = meme().personalizedFor('p1');
    final nextOnStage = [
      for (final author in meme().votingOrder.take(4))
        meme().entries[author]!.imageId,
    ];
    expect(view.prefetch.take(nextOnStage.length), nextOnStage);
    expect(view.prefetch, containsAll(meme().upcoming['p1']!.take(4)));
    // A player may fetch exactly what its view names and what was played.
    for (final id in view.prefetch) {
      expect(meme().mayStream('p1', id), isTrue);
    }
    final unknown = meme().templates.keys.firstWhere(
      (id) =>
          !view.templates.containsKey(id) &&
          !meme().upcoming.values.any((q) => q.contains(id)),
    );
    expect(meme().mayStream('p1', unknown), isFalse);
  });

  test('changed rerolls draw the next round again', () async {
    await start(rerolls: 2);
    await send(const SetMemeStreamingEvent(true));
    expect(meme().upcoming['p1'], hasLength(3));
    await send(const SetMemeRoundSettingsEvent(rerolls: 6));
    expect(meme().upcoming['p1'], hasLength(7));
  });

  test('the saved game keeps the queues, switching off drops them', () async {
    await start();
    await send(const SetMemeStreamingEvent(true));
    final restored = MemeState.fromJson(
      jsonDecode(jsonEncode(meme().toJson())) as Map<String, dynamic>,
    );
    expect(restored.streamed, isTrue);
    expect(restored.upcoming, meme().upcoming);
    await send(const SetMemeStreamingEvent(false));
    expect(meme().upcoming, isEmpty);
    expect(meme().personalizedFor('p1').prefetch, isEmpty);
  });
}
