/// The quiz design (#97) on the TV and the player views.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/presentation/app.dart';
import 'package:quizmo/presentation/common/quiz_design_theme.dart';
import 'package:quizmo/presentation/common/quizmo_theme.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/spectator/spectator_session_cubit.dart';
import 'package:quizmo/presentation/spectator/tv_canvas.dart';
import 'package:quizmo/presentation/spectator/tv_page.dart';

final _logo = MediaAsset.upload(
  Uint8List.fromList(
    utf8.encode(
      '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10">'
      '<rect width="20" height="10" fill="#f00"/></svg>',
    ),
  ),
  'svg',
);

void main() {
  Future<void> show(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        theme: QuizmoApp.buildTheme(Brightness.dark),
        home: Scaffold(body: child),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  test('an empty design keeps the normal theme', () {
    final normal = QuizmoApp.buildTheme(Brightness.dark);
    final designed = designedTheme(QuizDesign.none, Brightness.dark);
    expect(designed.colorScheme, normal.colorScheme);
  });

  test('colours, brightness and font follow the design', () {
    final light = designedTheme(
      const QuizDesign(
        backgroundColor: 0xFAF3E0,
        accentColor: 0x8E24AA,
        font: QuizFont.serif,
      ),
      Brightness.dark,
    );
    expect(light.brightness, Brightness.light);
    expect(light.colorScheme.surface, const Color(0xFFFAF3E0));
    expect(light.colorScheme.onSurface, Colors.black);
    expect(light.colorScheme.primary, const Color(0xFF8E24AA));
    expect(light.colorScheme.onPrimary, Colors.white);
    expect(light.textTheme.bodyMedium?.fontFamily, 'Georgia');
    final dark = designedTheme(
      const QuizDesign(backgroundColor: 0x0B132B),
      Brightness.light,
    );
    expect(dark.brightness, Brightness.dark);
    expect(dark.colorScheme.onSurface, Colors.white);
  });

  testWidgets('the TV shows the logo in the lobby and in the corner', (
    tester,
  ) async {
    final game = GameState(
      design: QuizDesign(logo: _logo, backgroundColor: 0x14213D),
    );
    await show(
      tester,
      TvScreen(
        state: SpectatorSessionState(
          status: QuizClientStatus.connected,
          game: game,
          snapshotReceivedAt: DateTime.now(),
        ),
        joinUri: Uri.parse('http://192.168.1.42:8080'),
      ),
    );
    // Header corner and lobby.
    expect(find.byKey(const ValueKey('design-logo')), findsNWidgets(2));
    final theme = Theme.of(
      tester.element(find.byKey(const ValueKey('design-logo')).first),
    );
    expect(theme.colorScheme.surface, const Color(0xFF14213D));
  });

  testWidgets('without a design the TV keeps the Quizmo look', (tester) async {
    await show(tester, const TvCanvas(game: GameState()));
    expect(find.byKey(const ValueKey('design-logo')), findsNothing);
    expect(find.text('Quizmo'), findsOneWidget);
  });

  testWidgets('the preview canvas paints the design background', (
    tester,
  ) async {
    await show(
      tester,
      const TvCanvas(
        game: GameState(design: QuizDesign(backgroundColor: 0x2D6A4F)),
      ),
    );
    // The stage backdrop paints the surface colour of the designed theme.
    expect(
      find.descendant(
        of: find.byType(TvCanvas),
        matching: find.byType(QuizmoBackdrop),
      ),
      findsOneWidget,
    );
    final theme = Theme.of(tester.element(find.byType(TvScreen)));
    expect(theme.colorScheme.surface, const Color(0xFF2D6A4F));
  });
}
