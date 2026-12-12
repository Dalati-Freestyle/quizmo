/// The host setting "TV-Töne" (`GameState.tvSounds`): a setting of the
/// session, on by default, public for guests and kept in saved games.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

void main() {
  late QuizEngineBloc engine;
  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  setUp(() {
    engine = QuizEngineBloc(
      questionBank: const [
        TrueFalseQuestion(id: 'q', prompt: 'q', correctAnswer: true),
      ],
    );
  });
  tearDown(() => engine.close());

  test('the host switches the TV sounds off and on', () async {
    expect(engine.state.game.tvSounds, isTrue);
    final states = <QuizEngineState>[];
    final subscription = engine.stream.listen(states.add);
    addTearDown(subscription.cancel);

    await send(const SetTvSoundsEvent(true));
    expect(states, isEmpty, reason: 'nothing changed, nothing is published');

    await send(const SetTvSoundsEvent(false));
    expect(engine.state.game.tvSounds, isFalse);
    // TVs learn it from their (redacted) snapshot, the co-host too.
    expect(engine.state.game.redactedForPlayers().tvSounds, isFalse);
    expect(engine.publishedGame.tvSounds, isFalse);
    expect(engine.state.game.coHostView().tvSounds, isFalse);

    await send(const SetTvSoundsEvent(true));
    expect(engine.state.game.tvSounds, isTrue);
    expect(states, hasLength(2));
  });

  test('round-trips through JSON and defaults to on in older saves', () {
    const on = GameState();
    final off = on.copyWith(tvSounds: false);
    expect(on.toJson().containsKey('tvSounds'), isFalse);
    expect(off.toJson()['tvSounds'], isFalse);
    for (final game in [on, off]) {
      final restored = GameState.fromJson(
        jsonDecode(jsonEncode(game.toJson())) as JsonMap,
      );
      expect(restored.tvSounds, game.tvSounds);
      expect(restored, game);
    }
    expect(off, isNot(on));
    expect(off.copyWith(chatOnTv: true).tvSounds, isFalse);
    // A saved game from before the setting existed.
    final old = on.toJson()..remove('tvSounds');
    expect(GameState.fromJson(old).tvSounds, isTrue);
  });
}
