import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' hide DiagnosticLevel;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide DiagnosticLevel;
import 'package:quizmo/core/diagnostics/diagnostic_log.dart';
import 'package:quizmo/core/diagnostics/diagnostics_collector.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/presentation/diagnostics/device_diagnostics.dart';
import 'package:quizmo/presentation/diagnostics/device_diagnostics_tile.dart';
import 'package:quizmo/presentation/diagnostics/diagnostics_panel.dart';
import 'package:quizmo/presentation/diagnostics/host_log_store.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/quizmaster/host_server_cubit.dart';
import 'package:quizmo/presentation/settings/experimental_settings.dart';

final class _Memory implements HostLogFile {
  String? contents;
  @override
  Future<String?> read() async => contents;
  @override
  Future<void> write(String contents) async => this.contents = contents;
}

final class _Switch extends ExperimentalSwitchStore {
  _Switch() : super('test', byDefault: true);
  bool? saved;
  @override
  Future<void> save(bool on) async => saved = on;
}

Map<String, String> unzip(Uint8List bytes) => {
  for (final file in ZipDecoder().decodeBytes(bytes).files)
    file.name: utf8.decode(file.content),
};

Widget app(Widget child) => MaterialApp(
  locale: const Locale('de'),
  localizationsDelegates: const [
    AppLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  testWidgets('the host switches, sees who is missing and exports', (
    tester,
  ) async {
    final settings = _Switch();
    CollectDiagnosticsSettings.useStore(settings);
    final room = DiagnosticsCollector(hostLog: DiagnosticLog());
    room.connected('player-1', DiagnosticRole.player, name: 'Ada');
    final engine = QuizEngineBloc();
    final host = HostServerCubit(engine: engine, diagnostics: room);
    Uint8List? saved;
    await tester.pumpWidget(
      app(
        BlocProvider<HostServerCubit>.value(
          value: host,
          child: DiagnosticsControls(
            save: (bytes, _) async {
              saved = bytes;
              return true;
            },
          ),
        ),
      ),
    );
    expect(find.text('Protokolle da: 0 von 1 Geräten'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('diagnostics-export')));
    await tester.pumpAndSettle();
    expect(find.text('Diagnose-Protokoll gespeichert.'), findsOneWidget);
    expect(unzip(saved!)['overview.txt'], contains('P1: player, connected'));
    expect(unzip(saved!)['overview.txt'], isNot(contains('Ada')));

    await tester.tap(find.byKey(const ValueKey('diagnostics-names')));
    await tester.tap(find.byKey(const ValueKey('diagnostics-collect')));
    await tester.pumpAndSettle();
    expect(room.enabled, isFalse);
    expect(settings.saved, isFalse);
    await tester.tap(find.byKey(const ValueKey('diagnostics-export')));
    await tester.pumpAndSettle();
    expect(unzip(saved!)['overview.txt'], contains('Ada'));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await host.close();
      await engine.close();
    });
  });

  testWidgets('without a host (the preview) there is nothing to see', (
    tester,
  ) async {
    await tester.pumpWidget(app(const DiagnosticsControls()));
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('every device exports its own log and the last hosted game', (
    tester,
  ) async {
    final store = HostLogStore(_Memory());
    HostLogStore.instance = store;
    final last = DiagnosticLog()..add(DiagnosticKind.server, 'Last game');
    await store.write(last.entries);
    DiagnosticLog.device = DiagnosticLog()
      ..add(DiagnosticKind.app, 'App started');
    Uint8List? saved;
    await tester.pumpWidget(
      app(
        DeviceDiagnosticsTile(
          save: (bytes, _) async {
            saved = bytes;
            return true;
          },
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('settings-diagnostics')));
    await tester.pumpAndSettle();
    final files = unzip(saved!);
    expect(files['devices/device.txt'], contains('App started'));
    expect(files['devices/last-hosted-game.txt'], contains('Last game'));
  });

  test('the log of the host survives a crash of the last game only', () async {
    final file = _Memory();
    final store = HostLogStore(file);
    DiagnosticsCollector start() =>
        DiagnosticsCollector(hostLog: DiagnosticLog());

    final first = start()..hostLog.add(DiagnosticKind.app, 'Before the game');
    HostLogJournal(first, continued: false, store: store);
    first.hostLog.addError(StateError('crash'), StackTrace.current);
    await Future<void>.delayed(
      HostLogJournal.errorInterval + const Duration(milliseconds: 200),
    );
    // Nobody closed it: the app is gone.
    expect(file.contents, contains('crash'));
    expect(file.contents, isNot(contains('Before the game')));

    final second = start();
    final journal = HostLogJournal(second, continued: true, store: store);
    second.hostLog.add(DiagnosticKind.phase, 'Goes on');
    await journal.close();
    expect(second.earlierHostEntries.single.message, contains('crash'));
    expect((await store.read()).map((entry) => entry.message), [
      contains('crash'),
      'Goes on',
    ]);

    final third = start();
    final next = HostLogJournal(third, continued: false, store: store);
    third.hostLog.add(DiagnosticKind.phase, 'New game');
    await next.close();
    expect((await store.read()).single.message, 'New game');
    file.contents = 'broken';
    expect(await store.read(), isEmpty);
  });

  test('uncaught errors are noted and still shown', () {
    final before = FlutterError.onError;
    final dispatcher = PlatformDispatcher.instance;
    final beforeAsync = dispatcher.onError;
    addTearDown(() {
      FlutterError.onError = before;
      dispatcher.onError = beforeAsync;
    });
    final shown = <Object>[];
    FlutterError.onError = (details) => shown.add(details.exception);
    dispatcher.onError = null;
    final log = DiagnosticLog();
    recordUncaughtErrors(log);
    FlutterError.onError!(
      FlutterErrorDetails(
        exception: StateError('in a view'),
        stack: StackTrace.current,
      ),
    );
    expect(dispatcher.onError!(StateError('later'), StackTrace.current), false);
    expect(shown, hasLength(1));
    expect(log.entries.map((entry) => entry.message), [
      contains('in a view'),
      contains('later'),
    ]);
    expect(log.entries.first.level, DiagnosticLevel.error);
    expect(log.entries.first.stack, contains('diagnostics_ui_test'));
  });
}
