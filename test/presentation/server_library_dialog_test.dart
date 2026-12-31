@TestOn('vm')
/// Giving an app the key of the fixed meme sets of its server (#228).
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/crypto/library_key.dart';
import 'package:quizmo/core/net/meme_server_store.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_server_access.dart';
import 'package:quizmo/presentation/memes/server_library/library_key_store.dart';
import 'package:quizmo/presentation/memes/server_library/server_library.dart';
import 'package:quizmo/presentation/memes/server_library/server_library_dialog.dart';
import 'package:quizmo/presentation/settings/internet_host/internet_host_store.dart';

class _Server extends Fake implements MemeServerStore {
  String? problem;

  @override
  Future<List<MemeServerSetInfo>> catalog() async {
    if (problem case final problem?) throw MemeServerException(problem);
    return const [
      MemeServerSetInfo(id: 'a', versionId: '1', name: 'A', count: 40),
      MemeServerSetInfo(id: 'b', versionId: '1', name: 'B', count: 2),
    ];
  }
}

void main() {
  final key = LibraryKey.random();
  final origin = Uri.parse('https://quiz.example.com');
  late _Server server;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    InternetHostStore.useStore(InternetHostStore());
    LibraryKeyStore.useStore(LibraryKeyStore());
    await InternetHostStore.instance.save(InternetHostConfig(origin: origin));
    server = _Server();
    MemeServerAccess.use(MemeServerAccess(server));
    pasteLibraryKeyPicture = () async => null;
    addTearDown(() => MemeServerAccess.use(MemeServerAccess(null)));
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showServerLibraryDialog(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String? content) async {
    pickLibraryKeyFile = () async =>
        content == null ? null : Uint8List.fromList(utf8.encode(content));
    await tester.tap(find.byKey(const ValueKey('server-library-choose')));
    await tester.pumpAndSettle();
  }

  String status(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('server-library-status')))
      .data!;

  testWidgets('the key file is taken, kept and removed', (tester) async {
    await open(tester);
    expect(status(tester), 'Dieses Gerät ist noch nicht freigeschaltet.');
    await choose(tester, null);
    await choose(tester, 'hello');
    expect(status(tester), startsWith('Darin steht kein Schlüssel'));
    await choose(tester, key.text.replaceFirst('|1|', '|2|'));
    expect(status(tester), startsWith('Dieser Code stammt aus einem neueren'));
    expect(await LibraryKeyStore().load(), isNull);

    await choose(tester, '${key.text}\n');
    expect(status(tester), 'Alles bereit. Sets: 2, Vorlagen: 42.');
    expect(await LibraryKeyStore().load(), key);
    // It is never shown again.
    expect(find.textContaining(key.text.split('|').last), findsNothing);

    server.problem = 'Der Server verlangt eine Anmeldung.';
    final check = find.byKey(const ValueKey('server-library-check'));
    await tester.ensureVisible(check);
    await tester.pumpAndSettle();
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(status(tester), 'Der Server verlangt eine Anmeldung.');

    server.problem = null;
    await tester.tap(find.byKey(const ValueKey('server-library-remove')));
    await tester.pumpAndSettle();
    expect(status(tester), 'Dieses Gerät ist noch nicht freigeschaltet.');
    expect(await LibraryKeyStore().load(), isNull);
  });

  testWidgets('pasting takes the key as text', (tester) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData' && clipboard != null
          ? {'text': clipboard}
          : null,
    );
    await open(tester);
    await tester.ensureVisible(
      find.byKey(const ValueKey('server-library-paste')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('server-library-paste')));
    await tester.pumpAndSettle();
    expect(status(tester), startsWith('In der Zwischenablage'));
    clipboard = key.text;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.pumpAndSettle();
    expect(status(tester), 'Alles bereit. Sets: 2, Vorlagen: 42.');
  });

  testWidgets('without a server it leads to its settings', (tester) async {
    await InternetHostStore.instance.save(const InternetHostConfig());
    await open(tester);
    expect(status(tester), startsWith('Richte zuerst'));
    expect(find.byKey(const ValueKey('server-library-server')), findsOneWidget);
  });

  test('the store follows server and key', () async {
    expect(await openServerLibrary(), isNull);
    await LibraryKeyStore.instance.save(key);
    final first = await openServerLibrary();
    expect(first, isNotNull);
    expect(await openServerLibrary(), same(first));
    await LibraryKeyStore.instance.save(LibraryKey.random());
    expect(await openServerLibrary(), isNot(same(first)));
    await InternetHostStore.instance.save(const InternetHostConfig());
    expect(await openServerLibrary(), isNull);
  });

  test('the newest number belongs to its key', () async {
    final store = LibraryKeyStore.instance;
    await store.save(key);
    await store.noteNewest(key, 7);
    await store.noteNewest(key, 5);
    final again = LibraryKeyStore();
    await again.load();
    expect(again.newest, 7);
    await again.save(LibraryKey.random());
    expect(again.newest, 0);
  });
}
