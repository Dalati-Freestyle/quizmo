@TestOn('vm')
/// Unlocking one device for the fixed meme sets with another (#228), over a
/// real relay.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/backend/fixed_blocks.dart';
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/crypto/device_code.dart';
import 'package:quizmo/core/crypto/library_key.dart';
import 'package:quizmo/core/data/meme_store_writer.dart';
import 'package:quizmo/core/net/device_unlock.dart';
import 'package:quizmo/core/net/relay_access.dart';
import 'package:quizmo/presentation/common/qr_picture.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_server_access.dart';
import 'package:quizmo/presentation/memes/server_library/library_key_store.dart';
import 'package:quizmo/presentation/memes/server_library/server_library_dialog.dart';
import 'package:quizmo/presentation/room_code/code_picture.dart';
import 'package:quizmo/presentation/room_code/read_code_dialog.dart';
import 'package:quizmo/presentation/settings/internet_host/internet_host_store.dart';

void main() {
  final key = LibraryKey.random();
  late RelayAccess access;

  /// Starts a relay with the sets of [key] and sets it up on this device.
  Future<void> start(WidgetTester tester) async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    FlutterSecureStorage.setMockInitialValues({});
    InternetHostStore.useStore(InternetHostStore());
    LibraryKeyStore.useStore(LibraryKeyStore());
    MemeServerAccess.use(MemeServerAccess(null));
    addTearDown(() => MemeServerAccess.use(MemeServerAccess(null)));
    pasteLibraryKeyPicture = () async => null;
    await tester.runAsync(() async {
      final free = await ServerSocket.bind('127.0.0.1', 0);
      final port = free.port;
      await free.close();
      final folder = await Directory.systemTemp.createTemp('quizmo-unlock');
      addTearDown(() => folder.deleteSync(recursive: true));
      final catalog = await key.catalogBlock();
      await File('${folder.path}/$catalog').writeAsBytes(
        await key.seal(
          catalog,
          utf8.encode(const MemeStoreCatalog(number: 1).encode()),
        ),
      );
      final server = InternetServer(
        fixedBlocks: FixedBlocks(folder),
        publicOrigin: Uri.parse('http://localhost:$port'),
        webClient: InMemoryWebClientBundle({
          'index.html': Uint8List.fromList(utf8.encode('<html></html>')),
        }),
      );
      await server.start(port: port);
      addTearDown(() => tester.runAsync(server.close));
      access = RelayAccess(origin: Uri.parse('http://localhost:$port'));
      await InternetHostStore.instance.save(
        InternetHostConfig(origin: access.origin),
      );
    });
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(900, 1600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showServerLibraryDialog(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// Lets the network work until [ready].
  Future<void> until(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 200 && !ready(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(ready(), isTrue);
  }

  Finder named(String name) => find.byKey(ValueKey(name));
  String textOf(WidgetTester tester, String name) =>
      tester.widget<Text>(named(name)).data!;

  testWidgets('a new device shows its code and is unlocked', (tester) async {
    await start(tester);
    await open(tester);
    expect(named('server-library-unlock'), findsNothing);
    await tester.tap(named('server-library-ask'));
    await until(
      tester,
      () =>
          named('device-code-status').evaluate().isNotEmpty &&
          textOf(tester, 'device-code-status').startsWith('Wartet'),
    );
    final code = DeviceCode.tryParse(
      tester.widget<CodePicture>(find.byType(CodePicture)).text,
    )!;
    expect(code.inBrowser, isFalse);
    // The code is passed on as a picture, its text stands nowhere.
    expect(find.textContaining('QUIZMO-DEVICE'), findsNothing);

    // A screenshot of the code must not carry the number, and the other way
    // round.
    final number = (await tester.runAsync(code.checkNumber))!;
    expect(named('device-check-number'), findsNothing);
    await until(
      tester,
      () =>
          tester.widget<ButtonStyleButton>(named('device-show-number')).enabled,
    );
    await tester.ensureVisible(named('device-show-number'));
    await tester.tap(named('device-show-number'));
    await tester.pump();
    expect(textOf(tester, 'device-check-number'), number);
    expect(find.byType(CodePicture), findsNothing);
    await tester.tap(named('device-show-code'));
    await tester.pump();
    expect(find.byType(CodePicture), findsOneWidget);
    await tester.ensureVisible(named('device-show-number'));
    await tester.tap(named('device-show-number'));
    await tester.pump();

    // The relay notes the device right after the answer to its upgrade.
    Future<DeviceUnlockResult> send(LibraryKey key) async {
      var result = DeviceUnlockResult.gone;
      for (var i = 0; i < 50 && result == DeviceUnlockResult.gone; i++) {
        result = (await tester.runAsync(
          () => sendLibraryKey(code, key, access: access),
        ))!;
      }
      return result;
    }

    // Somebody who saw the code sends a key of their own first.
    expect(await send(LibraryKey.random()), DeviceUnlockResult.sent);
    await until(
      tester,
      () => named('device-code-refused').evaluate().isNotEmpty,
    );
    expect(await LibraryKeyStore().load(), isNull);
    expect(await send(key), DeviceUnlockResult.sent);
    await until(tester, () => named('device-code-status').evaluate().isEmpty);
    await tester.pumpAndSettle();
    final kept = LibraryKeyStore();
    expect(await kept.load(), key);
    // It plays the sets but unlocks nobody.
    expect(kept.mayUnlockOthers, isFalse);
    expect(named('server-library-ask'), findsNothing);
    expect(named('server-library-unlock'), findsNothing);
  });

  testWidgets('an old code is thrown away, on a small phone', (tester) async {
    await start(tester);
    await open(tester, size: const Size(320, 568));
    await tester.ensureVisible(named('server-library-ask'));
    await tester.pumpAndSettle();
    await tester.tap(named('server-library-ask'));
    await until(
      tester,
      () =>
          named('device-code-status').evaluate().isNotEmpty &&
          textOf(tester, 'device-code-status').startsWith('Wartet'),
    );
    String shown() => tester.widget<CodePicture>(find.byType(CodePicture)).text;
    final first = shown();
    await tester.pump(DeviceCode.validity);
    await tester.pump();
    expect(textOf(tester, 'device-code-problem'), startsWith('Der Code ist'));
    expect(find.byType(CodePicture), findsNothing);
    await tester.tap(named('device-code-again'));
    await until(tester, () => find.byType(CodePicture).evaluate().isNotEmpty);
    expect(shown(), isNot(first));
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(await LibraryKeyStore().load(), isNull);
    // The time limits of the connections that were given up.
    await tester.pump(const Duration(seconds: 15));
  });

  testWidgets('the device with the key file unlocks another', (tester) async {
    await start(tester);
    await LibraryKeyStore.instance.save(key);
    await open(tester);
    expect(named('server-library-ask'), findsNothing);

    Future<void> read(DeviceCode code) async {
      await tester.tap(named('server-library-unlock'));
      await tester.pumpAndSettle();
      final picture = (await tester.runAsync(() => drawQrPicture(code.text)))!;
      pickCodePicture = () async => picture;
      await tester.tap(named('read-code-choose'));
      await until(
        tester,
        () =>
            named('device-unlock').evaluate().isNotEmpty ||
            named('read-code-problem').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
    }

    final elsewhere = (await tester.runAsync(
      () => DeviceUnlockRequest.create(Uri.parse('https://other.example.com')),
    ))!;
    await read(elsewhere.code);
    expect(textOf(tester, 'read-code-problem'), contains('anderen Quizmo'));
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();

    final request = (await tester.runAsync(
      () => DeviceUnlockRequest.create(access.origin, inBrowser: true),
    ))!;
    await read(request.code);
    expect(named('device-unlock-browser'), findsOneWidget);
    // The number stands nowhere: only the other device can tell it.
    final number = (await tester.runAsync(request.code.checkNumber))!;
    expect(find.textContaining(number), findsNothing);
    bool ready() =>
        tester.widget<ButtonStyleButton>(named('device-unlock')).enabled;
    expect(ready(), isFalse);

    // The number of a code that somebody put in its place.
    final wrong =
        '${number.substring(0, 18)}${(int.parse(number[18]) + 1) % 10}';
    await tester.enterText(named('device-number-field'), wrong);
    await until(
      tester,
      () => named('device-number-wrong').evaluate().isNotEmpty,
    );
    expect(ready(), isFalse);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(named('device-unlock-problem'), findsNothing);

    // Typed without the gaps it is grouped, and half a number is no mistake.
    final digits = number.replaceAll(' ', '');
    await tester.enterText(
      named('device-number-field'),
      digits.substring(0, 7),
    );
    await tester.pump();
    expect(named('device-number-wrong'), findsNothing);
    expect(ready(), isFalse);
    await tester.enterText(named('device-number-field'), '${digits}99');
    expect(
      tester.widget<TextField>(named('device-number-field')).controller!.text,
      number,
    );
    await until(tester, ready);

    // Nobody waits yet.
    await tester.tap(named('device-unlock'));
    await until(
      tester,
      () => named('device-unlock-problem').evaluate().isNotEmpty,
    );
    expect(textOf(tester, 'device-unlock-problem'), contains('wartet nicht'));

    LibraryKey? received;
    var waiting = false;
    final waiter = (await tester.runAsync(
      () async => request.wait(
        access: access,
        onKey: (key) => received = key,
        onWaiting: (now) => waiting = now,
      ),
    ))!;
    addTearDown(waiter.close);
    await until(tester, () => waiting);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.tap(named('device-unlock'));
    await until(tester, () => named('device-unlocked').evaluate().isNotEmpty);
    await until(tester, () => received != null);
    expect(received, key);
  });
}
