/// The style of the whole app (#162).
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/app.dart';
import 'package:quizmo/presentation/common/app_look.dart';
import 'package:quizmo/presentation/common/quiz_design_theme.dart';
import 'package:quizmo/presentation/common/quizmo_theme.dart';
import 'package:quizmo/presentation/common/role_selection_page.dart';
import 'package:quizmo/presentation/memes/meme_look.dart';
import 'package:quizmo/presentation/settings/app_look_choice.dart';
import 'package:quizmo/presentation/settings/app_look_settings.dart';
import 'package:quizmo/presentation/settings/look_style_settings.dart';

import '../helpers/memory_recovery_store.dart';

double contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  tearDown(() {
    AppLookSettings.useSettings(AppLookSettings());
    LookStyleSettings.useSettings(LookStyleSettings());
  });

  for (final style in LookStyle.values) {
    for (final brightness in Brightness.values) {
      test('${style.name} reads well in ${brightness.name}', () {
        final theme = appLookTheme(style, brightness);
        final s = theme.colorScheme;
        final c = theme.extension<QuizmoColors>()!;
        final pairs = {
          'text': (s.onSurface, s.surface),
          'quiet': (s.onSurfaceVariant, s.surface),
          'quiet on card': (s.onSurfaceVariant, s.surfaceContainerLow),
          'text on field': (s.onSurface, s.surfaceContainerHighest),
          'button': (s.onPrimary, s.primary),
          'link': (s.primary, s.surface),
          'selection': (s.onPrimaryContainer, s.primaryContainer),
          'chip': (s.onSecondaryContainer, s.secondaryContainer),
          'error': (s.error, s.surface),
          'error on card': (s.error, s.surfaceContainerLow),
          'error box': (s.onErrorContainer, s.errorContainer),
          'success': (c.success, s.surface),
          'success box': (c.onSuccessContainer, c.successContainer),
          'warning': (c.warning, s.surface),
          'warning box': (c.onWarningContainer, c.warningContainer),
        };
        expect([
          for (final MapEntry(:key, value: (a, b)) in pairs.entries)
            if (contrast(a, b) < 4.5)
              '$key ${contrast(a, b).toStringAsFixed(2)}',
        ], isEmpty);
      });
    }
  }

  testWidgets('a pushed page and a dialog inherit the style at once', (
    tester,
  ) async {
    final settings = AppLookSettings(initialStyle: LookStyle.circus);
    AppLookSettings.useSettings(settings);
    await tester.pumpWidget(QuizmoApp(recoveryStore: MemoryRecoveryStore()));
    await tester.pumpAndSettle();
    final home = tester.element(find.byType(RoleSelectionPage));
    expect(QuizmoColors.of(home).decorated, isTrue);

    settings.style.value = LookStyle.arcade;
    await tester.pumpAndSettle();
    final arcade = memeSkinFor(LookStyle.arcade).scheme(Brightness.dark);
    expect(Theme.of(home).colorScheme.primary, arcade.primary);
    expect(QuizmoColors.of(home).decorated, isFalse);

    late BuildContext page, library, dialog;
    Navigator.of(home).push(
      MaterialPageRoute<void>(
        builder: (context) {
          page = context;
          return MemeLook(
            child: Builder(
              builder: (context) {
                library = context;
                return const Scaffold();
              },
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(Theme.of(page).colorScheme.primary, arcade.primary);
    expect(MemeLook.active(page), isFalse);
    // The meme library wears the style of the app, no longer the gallery.
    expect(memeSkinOf(library).style, LookStyle.arcade);
    showDialog<void>(
      context: page,
      builder: (context) {
        dialog = context;
        return const AlertDialog(content: Text('x'));
      },
    );
    await tester.pumpAndSettle();
    expect(Theme.of(dialog).colorScheme.primary, arcade.primary);

    // Every change works in place.
    for (final style in LookStyle.values) {
      settings.style.value = style;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: style.name);
      expect(
        Theme.of(page).colorScheme.surface,
        appLookTheme(style, Brightness.dark).colorScheme.surface,
      );
    }
  });

  testWidgets('a game keeps the style of the session, the TV always', (
    tester,
  ) async {
    LookStyleSettings.useSettings(LookStyleSettings(fixed: true));
    Future<BuildContext> inside(GameState? game, {bool device = true}) async {
      late BuildContext inner;
      await tester.pumpWidget(
        AppLook(
          style: LookStyle.newspaper,
          brightness: Brightness.dark,
          child: MaterialApp(
            theme: appLookTheme(LookStyle.newspaper, Brightness.dark),
            home: QuizDesignTheme.of(
              game,
              followDevice: device,
              child: Builder(
                builder: (context) {
                  inner = context;
                  return const SizedBox();
                },
              ),
            ),
          ),
        ),
      );
      return inner;
    }

    final circus = quizmoScheme(Brightness.dark);
    for (final device in [true, false]) {
      var context = await inside(const GameState(), device: device);
      // Dark like the device, although the newspaper around it is light.
      expect(Theme.of(context).colorScheme.surface, circus.surface);
      expect(QuizmoColors.of(context).decorated, isTrue);
      context = await inside(
        const GameState(lookStyle: LookStyle.chat),
        device: device,
      );
      expect(memeSkinOf(context).style, LookStyle.chat);
      expect(Theme.of(context).brightness, Brightness.dark);
    }
    // Without a game a player keeps the app's style, a TV does not.
    expect(Theme.of(await inside(null)).brightness, Brightness.light);
    expect(
      Theme.of(await inside(null, device: false)).colorScheme.surface,
      circus.surface,
    );
  });

  testWidgets('the choice in the settings', (tester) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = AppLookSettings(initialStyle: LookStyle.circus);
    AppLookSettings.useSettings(settings);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: AppStyleChoice())),
      ),
    );
    expect(find.text('Stil der App: Zirkus'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('settings-app-style')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-app-style-comic')));
    await tester.pumpAndSettle();
    expect(settings.style.value, LookStyle.comic);
    expect(tester.takeException(), isNull);
  });
}
