/// "Set up lights" in the Home Assistant settings.
library;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/net/home_assistant.dart';
import 'package:quizmo/core/net/home_assistant_lights.dart';
import 'package:quizmo/presentation/common/quizmo_theme.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/settings/home_assistant_lights_dialog.dart';

import '../helpers/fake_home_assistant.dart';

void main() {
  late FakeHomeAssistant server;
  late int stored;

  setUp(() {
    server = FakeHomeAssistant();
    stored = 0;
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final config = HomeAssistantConfig(
      baseUri: Uri.parse('http://ha.local:8123'),
      token: 'secret',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildQuizmoTheme(Brightness.dark),
        locale: const Locale('de'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => HomeAssistantLightsDialog(
                config: config,
                onStored: () async => stored++,
                lights: HomeAssistantLights(
                  config,
                  client: server.client,
                  checkPause: Duration.zero,
                ),
                sender: HomeAssistantSender(config, client: server.client),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  FilledButton saveButton(WidgetTester tester) =>
      tester.widget(find.byKey(const ValueKey('ha-lights-save')));

  testWidgets('choose lights, set up, try out', (tester) async {
    await open(tester);
    expect(find.text('Küche · Weißton und Helligkeit'), findsOneWidget);
    expect(find.text('Wohnzimmer · Farbe'), findsOneWidget);
    expect(saveButton(tester).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('ha-light-light.sofa')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ha-lights-save')));
    await tester.pumpAndSettle();
    expect(stored, 1);
    expect(LightSetup.fromAutomation(server.automation!).lightIds, {
      'light.sofa',
    });
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('ha-lights-try')));
    await tester.pump(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(server.events.first, 'quizmo_game_started');
    expect(server.events.last, 'quizmo_game_over');
  });

  testWidgets('closing during the demo gives the lights back', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('ha-light-light.sofa')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ha-lights-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ha-lights-try')));
    await tester.pump();
    await tester.tap(find.text('Schließen'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    expect(server.events.last, 'quizmo_game_aborted');
  });

  testWidgets('manual changes are only overwritten when asked to', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('ha-light-light.sofa')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ha-lights-save')));
    await tester.pumpAndSettle();
    server.automation!['mode'] = 'single';

    await tester.tap(find.byKey(const ValueKey('ha-light-light.oven')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ha-lights-save')));
    // The progress bar behind the question never settles.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(server.automation!['mode'], 'single');
    expect(stored, 1);

    await tester.tap(find.byKey(const ValueKey('ha-lights-save')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('ha-lights-confirm')));
    await tester.pumpAndSettle();
    expect(server.automation!['mode'], 'restart');
  });

  testWidgets('without the interface the automation can be copied', (
    tester,
  ) async {
    server.takesAutomations = false;
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('ha-light-light.sofa')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ha-lights-save')));
    await tester.pumpAndSettle();
    expect(stored, 0);
    expect(find.byKey(const ValueKey('ha-lights-copy')), findsOneWidget);
  });

  testWidgets('an unreachable server can be tried again', (tester) async {
    server.failWith = 401;
    await open(tester);
    expect(find.textContaining('lehnt das Token ab'), findsOneWidget);
    server.failWith = null;
    await tester.tap(find.text('Erneut versuchen'));
    await tester.pumpAndSettle();
    expect(find.text('Sofa'), findsOneWidget);
  });
}
