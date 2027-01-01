import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' hide DiagnosticLevel;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide DiagnosticLevel;
import 'package:quizmo/core/diagnostics/diagnostic_log.dart';
import 'package:quizmo/core/diagnostics/diagnostics_collector.dart';
import 'package:quizmo/core/diagnostics/diagnostics_export.dart';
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
  @override
  Future<void> delete() async => contents = null;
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
    final store = HostLogStore(_Memory(), _Memory());
    HostLogStore.instance = store;
    final last = DiagnosticLog()..add(DiagnosticKind.server, 'Last game');
    await store.write(StoredHostLog(run: last.id, entries: last.entries));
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
    final store = HostLogStore(file, _Memory());
    Future<List<String>> saved() async => [
      for (final entry in (await store.read()).before(DiagnosticLog()))
        entry.message,
    ];
    DiagnosticsCollector start() =>
        DiagnosticsCollector(hostLog: DiagnosticLog());

    final first = start()..hostLog.add(DiagnosticKind.app, 'Before the game');
    HostLogJournal(first, session: 'a', continued: false, store: store);
    first.hostLog.addError(StateError('crash'), StackTrace.current);
    await Future<void>.delayed(
      HostLogJournal.errorInterval + const Duration(milliseconds: 200),
    );
    // Nobody closed it: the app is gone.
    expect(file.contents, contains('crash'));
    expect(file.contents, isNot(contains('Before the game')));

    final second = start();
    final journal = HostLogJournal(
      second,
      session: 'a',
      continued: true,
      store: store,
    );
    second.hostLog.add(DiagnosticKind.phase, 'Goes on');
    await journal.close();
    expect(second.earlierHostEntries.single.message, contains('crash'));
    expect(await saved(), [contains('crash'), 'Goes on']);

    final third = start();
    final next = HostLogJournal(
      third,
      session: 'b',
      continued: false,
      store: store,
    );
    third.hostLog.add(DiagnosticKind.phase, 'New game');
    await next.close();
    expect(await saved(), ['New game']);
    // A file of an older version.
    file.contents = jsonEncode({
      'entries': [for (final entry in first.hostLog.entries) entry.toJson()],
    });
    expect(await saved(), hasLength(2));
    file.contents = 'broken';
    expect(await saved(), isEmpty);
  });

  group('a game that is opened again', () {
    late HostLogStore store;
    late _Memory devices;
    setUp(() => store = HostLogStore(_Memory(), devices = _Memory()));

    /// Opens the game [session] in the app run [run].
    Future<(DiagnosticsCollector, HostLogJournal)> open(
      DiagnosticLog run, {
      String session = 'a',
      bool continued = true,
    }) async {
      final room = DiagnosticsCollector(hostLog: run);
      final journal = HostLogJournal(
        room,
        session: session,
        continued: continued,
        playerNames: continued
            ? const {'player-1': 'Ada', 'player-2': 'Ben', 'player-3': 'Cem'}
            : const {},
        store: store,
      );
      await pumpEventQueue();
      return (room, journal);
    }

    /// Ada sent her log, Ben did not, a TV watched.
    void play(DiagnosticsCollector room) {
      room.hostLog.add(DiagnosticKind.phase, 'Round of the game');
      DiagnosticDevice join(String id, DiagnosticRole role, String log) =>
          room.connected(id, role, logId: log).device;
      void sent(DiagnosticDevice device, String log, String message) =>
          room.receive(
            device,
            log,
            entries: [
              DiagnosticEntry(
                seq: 7,
                atMicros: 1,
                level: DiagnosticLevel.info,
                kind: DiagnosticKind.connection,
                message: message,
              ),
            ],
            more: false,
            app: '1.12.0+241',
            platform: 'android',
          );
      final ada = join('player-1', DiagnosticRole.player, 'log-ada');
      room.connected('player-2', DiagnosticRole.player, logId: 'log-ben');
      sent(ada, 'log-ada', 'Seen by a phone');
      sent(join('conn-9', DiagnosticRole.tv, 'log-tv'), 'log-tv', 'Seen by TV');
      room.devices.forEach(room.disconnected);
    }

    Map<String, String> export(
      DiagnosticsCollector room, {
      bool withNames = false,
    }) => unzip(exportRoomDiagnostics(room, withNames: withNames));

    test('keeps the logs of the devices (#255)', () async {
      final run = DiagnosticLog();
      final (first, journal) = await open(run, continued: false);
      play(first);
      unawaited(journal.close());
      expect(devices.contents, isNull, reason: 'saving is still under way');

      final (second, again) = await open(run);
      final files = export(second);
      expect(files['devices/p1.txt'], contains('Seen by a phone'));
      expect(files['devices/tv1.txt'], contains('Seen by TV'));
      final overview = files['overview.txt']!;
      expect(
        overview,
        contains('P1: player, not connected any more, log complete'),
      );
      expect(overview, contains('1.12.0+241'));
      // Ben never sent one; Cem is known from the saved game only.
      for (final label in ['P2', 'P3']) {
        expect(
          overview,
          contains('$label: player, not connected any more, LOG MISSING'),
        );
      }
      expect(export(second, withNames: true)['overview.txt'], contains('Ada'));
      for (final name in ['Ada', 'Ben', 'Cem']) {
        expect(devices.contents, isNot(contains(name)));
      }
      // Ada comes back: only what is new is asked for, and she stays P1.
      final back = second.connected(
        'player-1',
        DiagnosticRole.player,
        logId: 'log-ada',
      );
      expect(back.returning, isTrue);
      expect(back.device.label, 'P1');
      expect(back.device.logs['log-ada']!.lastSeq, 7);

      // Opened and closed once more, nothing is lost.
      await again.close();
      final (third, _) = await open(DiagnosticLog());
      expect(export(third)['devices/p1.txt'], contains('Seen by a phone'));
    });

    test('has every entry of the host once (#256)', () async {
      int count(DiagnosticsCollector room, String text) =>
          text.allMatches(export(room)['timeline.txt']!).length;
      final run = DiagnosticLog()..add(DiagnosticKind.app, 'App started');
      final (first, journal) = await open(run, continued: false);
      play(first);
      await journal.close();

      // The app went on running.
      final (second, secondJournal) = await open(run);
      expect(second.earlierHostEntries, isEmpty);
      expect(count(second, 'Round of the game'), 1);
      expect(count(second, 'App started'), 1);
      second.hostLog.add(DiagnosticKind.phase, 'Opened again');
      await secondJournal.close();

      // The app was started again, and the game opened twice.
      final restarted = DiagnosticLog();
      for (var i = 0; i < 2; i++) {
        final (room, journal) = await open(restarted);
        expect(export(room).keys, contains('devices/host-before-restart.txt'));
        expect(count(room, 'Round of the game'), 1);
        expect(count(room, 'Opened again'), 1);
        room.hostLog.add(DiagnosticKind.phase, 'After the restart $i');
        await journal.close();
      }
      final (last, _) = await open(DiagnosticLog());
      for (final text in ['Round of the game', 'After the restart 0']) {
        expect(count(last, text), 1, reason: text);
      }
    });

    test('never shows the logs of another game', () async {
      final (first, journal) = await open(DiagnosticLog(), continued: false);
      play(first);
      await journal.close();
      final (other, _) = await open(DiagnosticLog(), session: 'b');
      expect(other.earlierHostEntries, isEmpty);
      final files = export(other);
      expect(files.values.join(), isNot(contains('Seen by')));
      expect(files['overview.txt'], isNot(contains('TV1')));
      await store.deleteDevices();
      expect(devices.contents, isNull);
    });

    test('survives a damaged file and a full store', () async {
      final (first, journal) = await open(DiagnosticLog(), continued: false);
      play(first);
      await journal.close();
      // Too little space for the entries: the devices are named all the same.
      final small = first.encodeDevices(session: 'a', maxSize: 10);
      final restored = DiagnosticsCollector(hostLog: DiagnosticLog())
        ..restoreDevices(small, session: 'a');
      expect(restored.devices, hasLength(3));
      expect(export(restored)['overview.txt'], contains('P1: player'));
      expect(export(restored)['overview.txt'], isNot(contains('complete')));
      devices.contents = '{"session":"a","devices":[{"id":4}]}';
      final (second, _) = await open(DiagnosticLog());
      expect(second.devices, hasLength(3));
    });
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
