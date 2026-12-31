@TestOn('vm')
/// Setting up the own server and choosing where the room opens (#229).
library;

import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/net/app_sign_in.dart';
import 'package:quizmo/core/net/relay_access.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/settings/internet_host/app_sign_in_links.dart';
import 'package:quizmo/presentation/settings/internet_host/host_place_picker.dart';
import 'package:quizmo/presentation/settings/internet_host/internet_host_dialog.dart';
import 'package:quizmo/presentation/settings/internet_host/internet_host_store.dart';
import 'package:quizmo/presentation/settings/internet_host/sign_in_return.dart';

void main() {
  final origin = Uri.parse('https://quiz.example.com');

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    InternetHostStore.useStore(InternetHostStore());
  });

  Widget app(Widget child) => MaterialApp(
    locale: const Locale('de'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    home: Scaffold(body: child),
  );

  test('a sign-in never moves on to another server', () async {
    const signIn = SessionSignIn('_oauth2_proxy=a');
    final store = InternetHostStore.instance;
    await store.save(
      InternetHostConfig(onServer: true, origin: origin, signIn: signIn),
    );
    final loaded = await InternetHostStore().load();
    expect(loaded.access!.headers, signIn.headers);
    expect(loaded.withServer(origin).signIn, isNotNull);
    expect(
      loaded.withServer(Uri.parse('https://other.example')).signIn,
      isNull,
    );
    expect(await store.relayAccess(), isNotNull);
    await store.save(loaded.withPlace(onServer: false));
    expect(await store.relayAccess(), isNull);
    expect(store.value.value.signIn, isNotNull);
  });

  test(
    'the browser comes back to a port of this device or by a link',
    () async {
      // The widget test binding would answer every request with 400.
      HttpOverrides.global = null;
      final desktop = await SignInReturn.open(
        doneText: 'Fertig',
        appLinks: false,
      );
      addTearDown(desktop.close);
      final wrong = await http.get(
        Uri.parse('http://127.0.0.1:${desktop.port}/other?data=no'),
      );
      expect(wrong.statusCode, 404);
      final right = await http.get(
        Uri.parse('http://127.0.0.1:${desktop.port}/signin?data=yes'),
      );
      expect(right.body, 'Fertig');
      expect(await desktop.data, 'yes');

      final android = await SignInReturn.open(appLinks: true);
      addTearDown(android.close);
      expect(android.port, isNull);
      expect(AppSignInLinks.take('quizmo://handover?link=a'), isFalse);
      expect(AppSignInLinks.take('quizmo://signin?data=abc'), isTrue);
      expect(await android.data, 'abc');
    },
  );

  testWidgets('address, sign-in in the browser, ready', (tester) async {
    Uri? page;
    await tester.pumpWidget(
      app(
        InternetHostDialog(
          appLinks: true,
          probe: (access) async => access.signIn == null
              ? RelayProbe.signInNeeded
              : RelayProbe.ready,
          openPage: (uri) async {
            page = uri;
            return true;
          },
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('internet-host-address')),
      'http://quiz.example.com',
    );
    await tester.tap(find.byKey(const ValueKey('internet-host-check')));
    await tester.pumpAndSettle();
    expect(find.textContaining('https://'), findsWidgets);
    expect(InternetHostStore.instance.value.value.origin, isNull);

    await tester.enterText(
      find.byKey(const ValueKey('internet-host-address')),
      'quiz.example.com',
    );
    await tester.tap(find.byKey(const ValueKey('internet-host-check')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('internet-host-sign-in')));
      while (page == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    final appKey = page!.queryParameters['key']!;
    expect(page!.origin, origin.origin);
    expect(
      find.textContaining((await tester.runAsync(() => signInCode(appKey)))!),
      findsOneWidget,
    );

    await tester.runAsync(() async {
      final data = await sealSession(
        '_oauth2_proxy=a',
        appKey: appKey,
        origin: origin,
      );
      AppSignInLinks.take('quizmo://signin?data=$data');
      for (
        var i = 0;
        i < 200 && InternetHostStore.instance.value.value.signIn == null;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(InternetHostStore.instance.value.value.signIn, isA<SessionSignIn>());
    expect(find.textContaining('Alles bereit'), findsOneWidget);
  });

  testWidgets('the place is chosen once a server is set up', (tester) async {
    await tester.pumpWidget(app(const HostPlacePicker()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eigener Server'));
    await tester.pumpAndSettle();
    // Nothing set up yet: the settings open, and closing them changes nothing.
    expect(find.byType(InternetHostDialog), findsOneWidget);
    await tester.tap(find.text('Schließen'));
    await tester.pumpAndSettle();
    expect(InternetHostStore.instance.value.value.onServer, isFalse);

    await InternetHostStore.instance.save(InternetHostConfig(origin: origin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eigener Server'));
    await tester.pumpAndSettle();
    expect(InternetHostStore.instance.value.value.onServer, isTrue);
    expect(find.text('quiz.example.com'), findsOneWidget);
  });
}
