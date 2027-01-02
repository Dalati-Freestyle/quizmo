@TestOn('vm')
/// Changing the meme sets of the own server in the app (#260): the write
/// token, uploading, text boxes, renaming and removing.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/crypto/library_key.dart';
import 'package:quizmo/core/data/background.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_library_writer.dart';
import 'package:quizmo/core/net/relay_access.dart';
import 'package:quizmo/core/net/sealed_meme_store.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_box_editor.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_server_access.dart';
import 'package:quizmo/presentation/memes/server_library/library_key_store.dart';
import 'package:quizmo/presentation/memes/server_library/library_write_token.dart';
import 'package:quizmo/presentation/memes/server_library/server_library.dart';
import 'package:quizmo/presentation/settings/internet_host/internet_host_store.dart';

const _token = 'abcdefghijklmnopqrstuvwxyz-0123456789';
const _box = MemeTextBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.3);

/// The interface of `lib/backend/library_store.dart` in memory.
class _Server {
  final blocks = <String, Uint8List>{};
  bool down = false;
  late final client = MockClient(answer);

  String _tag(String id) => '"${sha256.convert(blocks[id]!)}"';

  Future<http.Response> answer(http.Request request) async {
    if (down) throw http.ClientException('down');
    final [place, id] = request.url.pathSegments;
    if (place == 'blocks') {
      return blocks[id] == null
          ? http.Response('', 404)
          : http.Response.bytes(blocks[id]!, 200);
    }
    if (request.headers['authorization'] != 'Bearer $_token') {
      return http.Response('', 401);
    }
    if (id.isEmpty) {
      return http.Response(
        jsonEncode({
          'used': 3 << 29,
          'limit': 10 << 30,
          'blocks': [
            for (final entry in blocks.entries)
              {'id': entry.key, 'bytes': entry.value.length},
          ],
        }),
        200,
      );
    }
    final there = blocks.containsKey(id);
    switch (request.method) {
      case 'PUT':
        if (request.headers['if-match'] case final tag?) {
          if (!there || tag != _tag(id)) return http.Response('', 412);
        } else if (there) {
          return http.Response('', 412);
        }
        blocks[id] = request.bodyBytes;
        return http.Response('', there ? 204 : 201);
      case 'DELETE':
        blocks.remove(id);
        return http.Response('', 204);
      default:
        return there
            ? http.Response.bytes(blocks[id]!, 200, headers: {'etag': _tag(id)})
            : http.Response('', 404);
    }
  }
}

MemeImage _meme(int width, {List<MemeTextBox> boxes = const []}) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 10))),
    'png',
  ),
  name: 'meme$width',
  boxes: boxes,
);

void main() {
  final origin = Uri.parse('https://quiz.example.com');
  final access = RelayAccess(origin: origin);
  final key = LibraryKey.random();
  final plain = _meme(20);
  final tagged = _meme(21, boxes: const [_box]);
  late _Server server;
  late MemeSet set;

  setUp(() async {
    runBackgroundWorkInline = true;
    addTearDown(() => runBackgroundWorkInline = false);
    FlutterSecureStorage.setMockInitialValues({});
    InternetHostStore.useStore(InternetHostStore());
    LibraryKeyStore.useStore(LibraryKeyStore());
    LibraryWriteTokenStore.useStore(LibraryWriteTokenStore());
    await InternetHostStore.instance.save(InternetHostConfig(origin: origin));
    await LibraryKeyStore.instance.save(key);
    server = _Server();
    MemeServerAccess.use(
      MemeServerAccess(
        SealedMemeStore(access: access, key: key, client: server.client),
      ),
    );
    addTearDown(() => MemeServerAccess.use(MemeServerAccess(null)));
    MemeLibraryAccess.use(MemeLibraryAccess(MemeLibraryRepository.memory()));
    await MemeLibraryAccess.instance.update((library) {
      final (next, created) = library.createSet('Kiste');
      return next.addToSet(created.id, [plain, tagged]);
    });
    set = MemeLibraryAccess.instance.library.value!.sets.values.single;
  });

  MemeLibraryWriter writer() => MemeLibraryWriter(
    access: access,
    key: key,
    token: _token,
    client: server.client,
  );

  /// Lets real work (encryption) and the widgets take turns.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await settle(tester);
  }

  Finder keyed(String key) => find.byKey(ValueKey(key));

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
    await tap(tester, find.text('open'));
  }

  void testApp(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(
        name,
        (tester) => http.runWithClient(() => body(tester), () => server.client),
      );

  testApp('the token is tried out, kept for this server and removed', (
    tester,
  ) async {
    await open(tester);
    expect(keyed('server-library-stop-writing'), findsNothing);
    await tap(tester, keyed('server-library-manage'));
    await tester.enterText(keyed('write-token-field'), 'wrong');
    await tap(tester, keyed('write-token-save'));
    expect(
      find.text('Der Server nimmt dieses Schreib-Token nicht an.'),
      findsOneWidget,
    );
    expect(await LibraryWriteTokenStore.instance.load(origin), isNull);

    await tester.enterText(keyed('write-token-field'), ' $_token\n');
    await tap(tester, keyed('write-token-save'));
    expect(find.text('Auf dem Server liegt noch kein Set.'), findsOneWidget);
    expect(find.text('1,5 von 10,0 GB belegt'), findsOneWidget);
    expect(await LibraryWriteTokenStore.instance.load(origin), _token);
    expect(
      await LibraryWriteTokenStore.instance.load(
        Uri.parse('https://other.example.com'),
      ),
      isNull,
    );

    await tap(tester, find.byType(BackButton));
    await tap(tester, keyed('server-library-stop-writing'));
    expect(await LibraryWriteTokenStore.instance.load(origin), isNull);
  });

  testApp('a set goes up, gets text boxes and another name', (tester) async {
    await LibraryWriteTokenStore.instance.save(origin, _token);
    await open(tester);
    await tap(tester, keyed('server-library-manage'));
    await tap(tester, keyed('server-sets-upload'));
    await tap(tester, keyed('upload-set-${set.id}'));
    expect(find.text('„Kiste“ liegt jetzt auf dem Server.'), findsOneWidget);
    expect(MemeServerAccess.instance.info(set.id)?.ref, set.ref);

    await tap(tester, keyed('server-set-${set.id}'));
    expect(keyed('server-template-${plain.id}'), findsOneWidget);
    await tap(tester, keyed('meme-filter-untagged'));
    expect(keyed('server-template-${tagged.id}'), findsNothing);

    await tap(
      tester,
      find
          .descendant(
            of: keyed('server-template-${plain.id}'),
            matching: find.byType(InkWell),
          )
          .first,
    );
    // The server goes away while somebody draws: nothing is lost.
    server.down = true;
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .pop(
          tester
              .widget<MemeBoxEditorPage>(find.byType(MemeBoxEditorPage))
              .image
              .withLayout(const [_box], null),
        );
    await settle(tester);
    expect(keyed('server-set-problem'), findsOneWidget);
    server.down = false;
    await tap(tester, find.text('Erneut versuchen'));
    expect(keyed('server-set-problem'), findsNothing);
    final stored = await tester.runAsync(() => writer().load(set.id));
    expect(stored!.images.first.boxes, const [_box]);
    // The copy on this device follows, so a game here shows the boxes too.
    expect(
      MemeLibraryAccess.instance.library.value!.images[plain.id]!.boxes,
      const [_box],
    );
  });

  testApp('templates and sets are removed after a question', (tester) async {
    await LibraryWriteTokenStore.instance.save(origin, _token);
    await tester.runAsync(() => writer().upload(set, [plain, tagged]));
    await open(tester);
    await tap(tester, keyed('server-library-manage'));
    await tap(tester, keyed('server-set-${set.id}'));
    await tap(
      tester,
      find.descendant(
        of: keyed('server-template-${plain.id}'),
        matching: find.byType(Checkbox),
      ),
    );
    await tap(tester, keyed('server-set-remove-selected'));
    await tap(tester, find.text('Abbrechen'));
    expect(keyed('server-template-${plain.id}'), findsOneWidget);
    await tap(tester, keyed('server-set-remove-selected'));
    await tap(tester, keyed('server-confirm'));
    expect(keyed('server-template-${plain.id}'), findsNothing);
    expect(keyed('server-template-${tagged.id}'), findsOneWidget);

    await tap(tester, find.byType(BackButton));
    await tap(tester, find.byTooltip('Aktionen für Kiste'));
    await tap(tester, find.text('Löschen'));
    await tap(tester, keyed('server-confirm'));
    expect(find.text('Auf dem Server liegt noch kein Set.'), findsOneWidget);
    await tap(tester, keyed('server-sets-clean-up'));
    // Two pictures and three states of the set.
    expect(find.textContaining('Aufgeräumt.'), findsOneWidget);
    expect(server.blocks.keys, [await tester.runAsync(key.catalogBlock)]);
    // This device keeps its own set.
    expect(
      MemeLibraryAccess.instance.library.value!.sets[set.id]!.imageIds,
      hasLength(2),
    );
  });
}
