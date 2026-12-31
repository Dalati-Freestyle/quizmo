/// The waits around a buzzer are settings of the host device (#236).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/simulation/preview_session.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/quizmaster/host_dashboard_page.dart';
import 'package:quizmo/presentation/settings/buzzer_timing_settings.dart';
import 'package:quizmo/presentation/settings/buzzer_timing_store.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    BuzzerTimingStore.useStore(BuzzerTimingStore());
  });
  tearDown(() => BuzzerTimingStore.useStore(BuzzerTimingStore()));

  final quiz = Quiz(
    id: 'quiz',
    name: 'Quiz',
    description: 'Test',
    category: 'Test',
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    questions: const [BuzzerQuestion(id: 'q', prompt: '?')],
  );

  List<Duration> waitsOf(QuizEngineBloc engine) => [
    engine.buzzerGraceWindow,
    engine.buzzerLead,
    engine.buzzerReadyTimeout,
    engine.expiryGrace,
  ];

  test('numbers are limited, and the defaults are those of the engine', () {
    final timing = BuzzerTiming({BuzzerWait.grace: 5, BuzzerWait.lead: 99999});
    expect(timing.millisOf(BuzzerWait.grace), 100);
    expect(timing.millisOf(BuzzerWait.lead), 5000);
    for (final bad in ['', '99', '2001', '3,5', '-200']) {
      expect(BuzzerWait.grace.parse(bad), isNull, reason: bad);
    }
    expect(BuzzerWait.grace.parse(' 500 '), 500);
    final standard = BuzzerTiming();
    expect(standard[BuzzerWait.expiry], QuizEngineBloc.defaultExpiryGrace);
    expect(standard[BuzzerWait.lead], QuizEngineBloc.defaultBuzzerLead);
    expect(
      standard[BuzzerWait.ready],
      QuizEngineBloc.defaultBuzzerReadyTimeout,
    );
    final engine = QuizEngineBloc(questionBank: const []);
    addTearDown(engine.close);
    expect(standard[BuzzerWait.grace], engine.buzzerGraceWindow);
  });

  test('a stored change applies to the next game and to the preview', () async {
    final before = hostEngineFor(quiz);
    addTearDown(before.close);
    await BuzzerTimingStore.instance.save(
      BuzzerTiming({
        BuzzerWait.grace: 700,
        BuzzerWait.lead: 2000,
        BuzzerWait.ready: 4000,
        BuzzerWait.expiry: 1500,
      }),
    );
    // Read again, like after a restart of the app.
    BuzzerTimingStore.useStore(BuzzerTimingStore());
    await BuzzerTimingStore.instance.load();
    const changed = [
      Duration(milliseconds: 700),
      Duration(milliseconds: 2000),
      Duration(milliseconds: 4000),
      Duration(milliseconds: 1500),
    ];
    final engine = hostEngineFor(quiz);
    addTearDown(engine.close);
    expect(waitsOf(engine), changed);
    expect(waitsOf(before), isNot(changed));
    final preview = PreviewSession(
      quiz,
      timing: BuzzerTimingStore.instance.timing.value,
    );
    addTearDown(preview.close);
    expect(waitsOf(preview.engine), changed);
  });

  testWidgets('typing stores valid numbers only, and there is a way back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: [AppLocalizations.delegate],
        home: Scaffold(
          body: SingleChildScrollView(child: BuzzerTimingSettings()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final grace = find.byKey(const ValueKey('settings-buzzer-grace'));
    final reset = find.byKey(const ValueKey('settings-buzzer-reset'));
    int stored() =>
        BuzzerTimingStore.instance.timing.value.millisOf(BuzzerWait.grace);
    String shown() => tester.widget<TextField>(grace).controller!.text;
    bool canReset() => tester.widget<ButtonStyleButton>(reset).enabled;

    expect(shown(), '350');
    expect(canReset(), isFalse);
    await tester.enterText(grace, '500');
    await tester.pumpAndSettle();
    expect(stored(), 500);
    await tester.enterText(grace, '50');
    await tester.pumpAndSettle();
    expect(stored(), 500);
    expect(find.text('Enter a whole number from 100 to 2000.'), findsOneWidget);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(shown(), '350');
    expect(stored(), 350);
    expect(canReset(), isFalse);
    expect(tester.takeException(), isNull);
  });
}
