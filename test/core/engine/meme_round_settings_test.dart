/// Rounds, times, rerolls and extra texts set by the host for the running
/// Meme-Party (#160): they apply at once, count times from the start of the
/// phase and never take back what was already used.
library;

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

import '../../support/manual_timers.dart';

MemeImage _template(String id) => MemeImage(
  asset: MediaAsset(id: id.padRight(64, '0'), mimeType: 'image/png'),
);

const _set = MemeSetRef(id: 'set', versionId: 'v1', name: 'classic');

void main() {
  late QuizEngineBloc engine;
  late ManualTimers timers;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  MemeState meme() => engine.state.game.meme!;

  Future<void> start({int rounds = 3}) async {
    timers = ManualTimers();
    engine = QuizEngineBloc(
      meme: MemeState.start(
        MemeFormat(
          sets: const [_set],
          rounds: rounds,
          writeSeconds: 60,
          voteSeconds: 20,
          rerolls: 2,
        ),
        [for (var i = 0; i < 6; i++) _template('t$i')],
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

  test('the settings change in the lobby, the quiz keeps its own', () async {
    await start();
    await send(
      const SetMemeRoundSettingsEvent(
        rounds: 7,
        writeSeconds: 90,
        voteSeconds: 0,
        rerolls: 10,
        extraTexts: 1,
      ),
    );
    expect(meme().rounds, 7);
    expect(meme().writeSeconds, 90);
    expect(meme().voteSeconds, 0);
    expect(meme().rerolls, 10);
    expect(meme().extraTexts, 1);
    await send(const StartMemeRoundEvent());
    expect(meme().deadlineMicros, 90 * 1000000);
  });

  test('out of range values are refused and change nothing', () async {
    await start();
    for (final event in const [
      SetMemeRoundSettingsEvent(rounds: 0),
      SetMemeRoundSettingsEvent(rounds: 51),
      SetMemeRoundSettingsEvent(writeSeconds: 3601),
      SetMemeRoundSettingsEvent(voteSeconds: -1),
      SetMemeRoundSettingsEvent(rerolls: 1000),
      SetMemeRoundSettingsEvent(extraTexts: 6),
    ]) {
      final before = meme();
      await send(event);
      expect(meme(), before, reason: '$event');
    }
  });

  test('the rounds never fall below the rounds already played', () async {
    await start();
    await send(const StartMemeRoundEvent());
    await send(const StartMemeRoundEvent());
    expect(meme().round, 1);
    await send(const SetMemeRoundSettingsEvent(rounds: 0));
    expect(meme().rounds, 3);
    await send(const SetMemeRoundSettingsEvent(rounds: 1));
    expect(meme().rounds, 1);
  });

  test('a changed time counts from the start of the phase', () async {
    await start();
    await send(const StartMemeRoundEvent());
    timers.advance(const Duration(seconds: 30));
    await pumpEventQueue();
    await send(const SetMemeRoundSettingsEvent(writeSeconds: 100));
    expect(meme().deadlineMicros, 100 * 1000000);
    // 0 = without limit lifts the running clock.
    await send(const SetMemeRoundSettingsEvent(writeSeconds: 0));
    expect(meme().deadlineMicros, isNull);
    timers.advance(const Duration(minutes: 10));
    await pumpEventQueue();
    expect(meme().phase, MemePhase.writing);
  });

  test('a time already over closes the phase like any expiry', () async {
    await start();
    await send(const StartMemeRoundEvent());
    timers.advance(const Duration(seconds: 30));
    await pumpEventQueue();
    await send(const SetMemeRoundSettingsEvent(writeSeconds: 10));
    timers.advance(Duration.zero);
    await pumpEventQueue();
    expect(meme().phase, isNot(MemePhase.writing));
  });

  test('rerolls and extra texts already used stay', () async {
    await start();
    await send(const StartMemeRoundEvent());
    await send(const RerollMemeEvent('p1'));
    await send(const RerollMemeEvent('p1'));
    expect(meme().rerollsUsed['p1'], 2);
    await send(const SetMemeRoundSettingsEvent(rerolls: 1, extraTexts: 0));
    expect(meme().rerollsUsed['p1'], 2);
    expect(meme().canReroll('p1'), isFalse);
    expect(meme().canReroll('p2'), isTrue);
    // A meme with the extra texts allowed when the round started is still
    // accepted, although the limit is lower now.
    final image = meme().assignments['p2']!;
    await send(
      SubmitMemeEvent(
        playerId: 'p2',
        entry: MemeEntry(
          imageId: image,
          texts: const ['a'],
          extras: const [
            MemeExtraText(
              box: MemeTextBox(left: 0.1, top: 0.1, right: 0.4, bottom: 0.3),
              text: 'extra',
            ),
          ],
        ),
        done: true,
      ),
    );
    expect(meme().entries.containsKey('p2'), isTrue);
    // This round keeps the old limit; the next one starts with the new one.
    expect(meme().allowedExtraTexts, 3);
    expect(meme().extraTexts, 0);
  });

  test('the overridden settings survive a recovery', () async {
    await start();
    await send(
      const SetMemeRoundSettingsEvent(rounds: 9, rerolls: 4, extraTexts: 2),
    );
    // The test templates carry no real picture ids, so they stay out.
    final restored = MemeState.fromJson(
      meme().copyWith(templates: const {}).toJson(),
    );
    expect(restored.rounds, 9);
    expect(restored.rerolls, 4);
    expect(restored.extraTexts, 2);
  });
}
