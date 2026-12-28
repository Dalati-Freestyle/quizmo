import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/app_release.dart';
import 'package:quizmo/presentation/common/app_update.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

AppRelease _release(String version, {bool beta = false, int? build}) =>
    AppRelease(
      version: AppVersion.tryParse(version, build: build)!,
      beta: beta,
      page: Uri.parse('https://example.test/$version'),
    );

AppUpdates _updates(
  List<AppRelease> releases, {
  String installed = '1.5.2+90',
  ReleaseChannel channel = ReleaseChannel.production,
  void Function()? onLoad,
}) => AppUpdates(
  supported: true,
  channel: channel,
  loadInstalled: () async => AppVersion.tryParse(installed),
  loadReleases: () async {
    onLoad?.call();
    return releases;
  },
);

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [AppLocalizations.delegate],
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    UpdateSettings.instance = UpdateSettings();
  });

  testWidgets('the start page names a newer production release (#85)', (
    tester,
  ) async {
    final updates = _updates([_release('1.6.0'), _release('1.5.2')]);
    await _pump(tester, UpdateBanner(updates: updates));
    expect(find.byKey(const ValueKey('update-banner')), findsOneWidget);
    expect(find.textContaining('1.6.0'), findsOneWidget);
    expect(find.textContaining('1.5.2+90'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('update-dismiss')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('update-banner')), findsNothing);
  });

  testWidgets('no hint when the app is up to date or the check is off', (
    tester,
  ) async {
    await _pump(tester, UpdateBanner(updates: _updates([_release('1.5.2')])));
    expect(find.byKey(const ValueKey('update-banner')), findsNothing);

    await UpdateSettings.instance.save(false);
    var asked = false;
    final off = _updates([_release('1.6.0')], onLoad: () => asked = true);
    await _pump(tester, UpdateBanner(key: UniqueKey(), updates: off));
    expect(asked, isFalse);
    expect(find.byKey(const ValueKey('update-banner')), findsNothing);
  });

  testWidgets('production settings mention a newer beta, betas do not', (
    tester,
  ) async {
    final releases = [_release('1.6.0', beta: true, build: 99)];
    await _pump(tester, UpdateSettingsSection(updates: _updates(releases)));
    expect(find.byKey(const ValueKey('update-newer-beta')), findsOneWidget);
    expect(find.textContaining('1.6.0 Beta (Build 99)'), findsOneWidget);

    await _pump(
      tester,
      UpdateSettingsSection(
        key: UniqueKey(),
        updates: _updates(
          releases,
          installed: '1.6.0+98',
          channel: ReleaseChannel.beta,
        ),
      ),
    );
    expect(find.byKey(const ValueKey('update-newer-beta')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('update-status'))).data,
      contains('1.6.0 Beta (Build 99)'),
    );
  });

  testWidgets(
    '"What\'s new?" shows the notes of the available release (#151)',
    (tester) async {
      final update = AppRelease(
        version: AppVersion.tryParse('1.6.0')!,
        beta: false,
        page: Uri.parse('https://example.test/1.6.0'),
        notes: const {
          'de': '## Neu\n- Etwas **Neues**',
          'en': '## New\n- Something **new**',
        },
      );
      await _pump(tester, UpdateBanner(updates: _updates([update])));
      await tester.tap(find.byKey(const ValueKey('update-notes')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('update-notes-dialog')), findsOneWidget);
      expect(find.text('New in Quizmo 1.6.0'), findsOneWidget);
      expect(
        find.textContaining('Something new', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('Etwas', findRichText: true), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('update-notes-dialog')), findsNothing);
    },
  );

  testWidgets('a release without notes opens its page instead', (tester) async {
    final opened = <Uri>[];
    late BuildContext context;
    await _pump(
      tester,
      Builder(
        builder: (found) {
          context = found;
          return const SizedBox();
        },
      ),
    );
    await showUpdateNotes(
      context,
      _release('1.6.0'),
      openPage: (page) async => opened.add(page),
    );
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://example.test/1.6.0')]);
    expect(find.byKey(const ValueKey('update-notes-dialog')), findsNothing);
  });

  testWidgets('the switch is stored and a manual check still works', (
    tester,
  ) async {
    var checks = 0;
    final updates = _updates([], onLoad: () => checks++);
    await _pump(tester, UpdateSettingsSection(updates: updates));
    expect(checks, 1);
    await tester.tap(find.byKey(const ValueKey('update-check-switch')));
    await tester.pumpAndSettle();
    final restarted = UpdateSettings();
    await restarted.load();
    expect(restarted.enabled.value, isFalse);

    await tester.tap(find.byKey(const ValueKey('update-check-now')));
    await tester.pumpAndSettle();
    expect(checks, 2);
    expect(find.textContaining('is up to date'), findsOneWidget);
  });
}
