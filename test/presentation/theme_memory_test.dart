/// What a snapshot must not cost (#216): the same theme stays the same
/// object, and the TV measures a question once.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/quiz_design_theme.dart';
import 'package:quizmo/presentation/common/quiz_markdown.dart';
import 'package:quizmo/presentation/common/quizmo_theme.dart';
import 'package:quizmo/presentation/memes/meme_look.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/spectator/tv_prompt.dart';

void main() {
  test('equal designs share one theme, different ones do not', () {
    QuizDesign design(int accent) => QuizDesign(accentColor: accent);
    final theme = designedTheme(design(0x3366ff), Brightness.dark);
    expect(
      identical(designedTheme(design(0x3366ff), Brightness.dark), theme),
      isTrue,
    );
    expect(
      designedTheme(design(0x3366ff), Brightness.light).brightness,
      Brightness.light,
    );
    expect(
      designedTheme(design(0xff3366), Brightness.dark).colorScheme.primary,
      const Color(0xffff3366),
    );

    final look = memeLookTheme(Brightness.dark, style: LookStyle.arcade);
    expect(
      identical(memeLookTheme(Brightness.dark, style: LookStyle.arcade), look),
      isTrue,
    );
    expect(
      identical(memeLookTheme(Brightness.dark, style: LookStyle.gallery), look),
      isFalse,
    );
  });

  test('the memory keeps the last themes only', () {
    final memory = ThemeMemory();
    var built = 0;
    ThemeData of(int key) => memory.of(key, () {
      built++;
      return ThemeData();
    });
    for (var i = 0; i < 40; i++) {
      of(i);
      of(0);
    }
    // The first is used all the time and stays, the second is long gone.
    expect(built, 40);
    of(1);
    expect(built, 41);
  });

  testWidgets('the TV measures again when the text or the width changes', (
    tester,
  ) async {
    Future<double> size(String prompt, double width) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: TvPrompt(
                prompt: prompt,
                lines: 2,
                style: const TextStyle(fontSize: 60, height: 1.2),
              ),
            ),
          ),
        ),
      );
      final text = find.descendant(
        of: find.byType(TvPrompt),
        matching: find.byType(QuizMarkdown),
      );
      return tester.widget<QuizMarkdown>(text).style!.fontSize!;
    }

    final long = 'word ' * 12;
    final wide = await size(long, 1200);
    expect(await size(long, 1200), wide);
    expect(await size('Short?', 1200), 60);
    expect(await size(long, 1200), wide);
    expect(await size(long, 700), lessThan(wide));
  });

  test('only another measurement of the clock leaves the page alone', () {
    const game = GameState();
    const state = PlayerSessionState(
      game: game,
      playerId: 'p',
      clockOffsetMicros: 10,
      roundTripMicros: 2000,
    );
    final measured = state.copyWith(
      clockOffsetMicros: 900,
      roundTripMicros: 1500,
    );
    expect(state.onlyClockMoved(measured), isTrue);
    expect(state.onlyClockMoved(measured.copyWith(hasBuzzed: true)), isFalse);
    // The very first measurement changes what the page says.
    const fresh = PlayerSessionState(game: game, playerId: 'p');
    expect(
      fresh.onlyClockMoved(fresh.copyWith(roundTripMicros: 1500)),
      isFalse,
    );
    // A buzzer about to open waits by that clock.
    final waiting = state.copyWith(
      game: const GameState(
        round: RoundState(release: BuzzerRelease(run: 1, opensAtMicros: 5)),
      ),
    );
    expect(
      waiting.onlyClockMoved(waiting.copyWith(clockOffsetMicros: 900)),
      isFalse,
    );
  });
}
