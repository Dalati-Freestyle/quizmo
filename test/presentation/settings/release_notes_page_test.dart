/// Settings → "Neuigkeiten" (#151): versions newest first, in the app
/// language, drafts only in beta builds and marked as drafts.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/release_notes.dart';
import 'package:quizmo/presentation/common/quiz_markdown.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/settings/locale_cubit.dart';
import 'package:quizmo/presentation/settings/release_notes_page.dart';
import 'package:quizmo/presentation/settings/settings_page.dart';

class _MemoryLanguageStore implements LanguagePreferenceStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}
}

// Approved examples live in memory only, never in release-notes/.
String _note(String version, String body, {bool approved = true}) =>
    '---\nversion: $version\napproved: $approved\n---\n\n$body\n';

final _files = {
  'release-notes/1.8.0.md': _note('1.8.0', '## Neu\n\n- Alte **Funktion**'),
  'release-notes/1.8.0.en.md': _note('1.8.0', '## New\n\n- Old **feature**'),
  'release-notes/1.10.0.md': _note('1.10.0', '## Neu\n\n- Neueste Funktion'),
  'release-notes/1.10.0.en.md': _note('1.10.0', '## New\n\n- Newest feature'),
  'release-notes/1.9.0.md': _note(
    '1.9.0',
    '## Behoben\n\n- Noch nicht bestätigt',
    approved: false,
  ),
  'release-notes/1.9.0.en.md': _note(
    '1.9.0',
    '## Fixed\n\n- Not approved yet',
    approved: false,
  ),
  'release-notes/2.0.0.md': 'broken file',
};

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required bool drafts,
    Locale locale = const Locale('de'),
    ReleaseNotesLoader? load,
  }) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: ReleaseNotesPage(
          key: UniqueKey(),
          load: load ?? () async => _files,
          showDrafts: drafts,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Versions of the cards from top to bottom.
  List<String> versions(WidgetTester tester) {
    final cards = [
      for (final element in find.byType(Card).evaluate())
        (
          key: (element.widget.key! as ValueKey<String>).value,
          top: tester.getTopLeft(find.byWidget(element.widget)).dy,
        ),
    ]..sort((a, b) => a.top.compareTo(b.top));
    return [for (final card in cards) card.key];
  }

  String markdownOf(WidgetTester tester, String version) => tester
      .widget<QuizMarkdown>(
        find.descendant(
          of: find.byKey(ValueKey('release-notes-$version')),
          matching: find.byType(QuizMarkdown),
        ),
      )
      .source;

  testWidgets('a production build lists approved versions, newest first', (
    tester,
  ) async {
    await pump(tester, drafts: false);
    expect(find.text('Neuigkeiten'), findsOneWidget);
    expect(versions(tester), ['release-notes-1.10.0', 'release-notes-1.8.0']);
    expect(find.text('Version 1.10.0'), findsOneWidget);
    expect(markdownOf(tester, '1.10.0'), '## Neu\n\n- Neueste Funktion');
    expect(markdownOf(tester, '1.8.0'), '## Neu\n\n- Alte **Funktion**');
    // The Markdown is rendered, not shown as source.
    expect(
      find.textContaining('Alte Funktion', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('**', findRichText: true), findsNothing);
    // No draft, and nothing of the broken file.
    expect(find.byKey(const ValueKey('release-notes-1.9.0')), findsNothing);
    expect(find.text('Entwurf'), findsNothing);
    expect(find.textContaining('broken', findRichText: true), findsNothing);
  });

  testWidgets('a beta build also shows drafts, marked with a word', (
    tester,
  ) async {
    await pump(tester, drafts: true);
    expect(versions(tester), [
      'release-notes-1.10.0',
      'release-notes-1.9.0',
      'release-notes-1.8.0',
    ]);
    expect(
      find.byKey(const ValueKey('release-notes-draft-1.9.0')),
      findsOneWidget,
    );
    expect(find.text('Entwurf'), findsOneWidget);
    expect(find.textContaining('noch nicht geprüft'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('release-notes-draft-1.10.0')),
      findsNothing,
    );
  });

  testWidgets('the notes follow the app language', (tester) async {
    await pump(tester, drafts: true, locale: const Locale('en'));
    expect(find.text("What's new"), findsOneWidget);
    expect(markdownOf(tester, '1.10.0'), '## New\n\n- Newest feature');
    expect(markdownOf(tester, '1.9.0'), '## Fixed\n\n- Not approved yet');
    expect(find.text('Draft'), findsOneWidget);
  });

  testWidgets('says so when there is nothing to show or loading fails', (
    tester,
  ) async {
    await pump(
      tester,
      drafts: false,
      load: () async => {
        'release-notes/1.9.0.md': _files['release-notes/1.9.0.md']!,
        'release-notes/1.9.0.en.md': _files['release-notes/1.9.0.en.md']!,
      },
    );
    expect(find.byType(Card), findsNothing);
    expect(find.text('Noch keine Neuigkeiten vorhanden.'), findsOneWidget);

    await pump(
      tester,
      drafts: false,
      load: () => Future.error(StateError('no assets')),
    );
    expect(
      find.text('Die Neuigkeiten konnten nicht geladen werden.'),
      findsOneWidget,
    );
  });

  testWidgets('the files of the repository ship with the app', (tester) async {
    // The real asset bundle: the page finds release-notes/ without a list.
    final bundled = await tester.runAsync(loadBundledReleaseNotes);
    expect(bundled, isNotNull);
    expect(bundled!.keys, contains('$kReleaseNotesFolder/1.9.0.md'));
    expect(bundled.keys, contains('$kReleaseNotesFolder/1.9.0.en.md'));
    expect(
      releaseNotesFor(bundled, german: true, includeDrafts: true),
      isNotEmpty,
    );
  });

  testWidgets('the settings open the page for hosts and players', (
    tester,
  ) async {
    for (final host in [true, false]) {
      final cubit = LocaleCubit(store: _MemoryLanguageStore());
      addTearDown(cubit.close);
      tester.view.physicalSize = const Size(900, 4800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(host),
          localizationsDelegates: const [AppLocalizations.delegate],
          home: BlocProvider.value(
            value: cubit,
            child: SettingsPage(
              hostSettings: host,
              loadVersion: () async => (version: '1.9.0', build: '143'),
              loadReleaseNotes: () async => _files,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final entry = find.byKey(const ValueKey('settings-release-notes'));
      expect(entry, findsOneWidget);
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byType(ReleaseNotesPage), findsOneWidget);
      // A test run is a production build: approved notes only.
      expect(find.text('Version 1.10.0'), findsOneWidget);
      expect(find.text('Version 1.9.0'), findsNothing);
    }
  });
}
