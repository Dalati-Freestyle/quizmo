/// Patch notes for users (#151): head and body of a notes file, the list the
/// app shows and the notes inside a GitHub release text.
///
/// Approved examples only exist here as strings: files in `release-notes/`
/// are approved by a human, never by a test or an agent.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/app_release.dart';
import 'package:quizmo/core/models/release_notes.dart';

String _note({
  String version = '1.9.0',
  Object approved = true,
  String body = '## Neu\n- Etwas Neues',
}) => '---\nversion: $version\napproved: $approved\n---\n\n$body\n';

void main() {
  group('ReleaseNote.parse', () {
    test('reads version, approval and the Markdown below the head', () {
      final note = ReleaseNote.parse(_note());
      expect(note.version.name, '1.9.0');
      expect(note.approved, isTrue);
      expect(note.approvedBy, isNull);
      expect(note.body, '## Neu\n- Etwas Neues');
      expect(ReleaseNote.parse(_note(approved: false)).approved, isFalse);
    });

    test('accepts Windows line ends, a BOM, comments and approvedBy', () {
      final note = ReleaseNote.parse(
        '﻿---\r\n# checked on Monday\r\nversion: 1.9.0\r\n\r\n'
        'approved: true\r\napprovedBy:  Ada L. \r\n---\r\n\r\nZeile 1\r\nZeile 2\r\n',
      );
      expect(note.approved, isTrue);
      expect(note.approvedBy, 'Ada L.');
      expect(note.body, 'Zeile 1\nZeile 2');
    });

    test('a later "---" belongs to the notes', () {
      final note = ReleaseNote.parse(_note(body: 'Oben\n\n---\n\nUnten'));
      expect(note.body, 'Oben\n\n---\n\nUnten');
    });

    test('broken files are rejected with a reason, never guessed', () {
      const broken = {
        'empty': '',
        'no head': '## Neu\n- x',
        'open head': '---\nversion: 1.9.0\napproved: true\n\n## Neu',
        'no version': '---\napproved: true\n---\nText',
        'short version': '---\nversion: 1.9\napproved: true\n---\nText',
        'version with v': '---\nversion: v1.9.0\napproved: true\n---\nText',
        'beta version': '---\nversion: 1.9.0-beta\napproved: true\n---\nText',
        'no approved': '---\nversion: 1.9.0\n---\nText',
        'approved yes': '---\nversion: 1.9.0\napproved: yes\n---\nText',
        'approved True': '---\nversion: 1.9.0\napproved: True\n---\nText',
        'approved quoted': '---\nversion: 1.9.0\napproved: "true"\n---\nText',
        'approved empty': '---\nversion: 1.9.0\napproved:\n---\nText',
        'approved twice':
            '---\nversion: 1.9.0\napproved: false\napproved: true\n---\nText',
        'unknown entry':
            '---\nversion: 1.9.0\naproved: true\napproved: false\n---\nText',
        'no colon': '---\nversion 1.9.0\napproved: true\n---\nText',
        'empty notes': '---\nversion: 1.9.0\napproved: true\n---\n\n  \n',
        'build marker':
            '---\nversion: 1.9.0\napproved: true\n---\n<!-- quizmo-build: 1 -->',
        'notes marker':
            '---\nversion: 1.9.0\napproved: true\n---\n<!-- quizmo-notes:de -->',
      };
      for (final MapEntry(key: name, value: source) in broken.entries) {
        expect(
          () => ReleaseNote.parse(source),
          throwsFormatException,
          reason: name,
        );
        expect(ReleaseNote.tryParse(source), isNull, reason: name);
      }
    });
  });

  test('file names state version and language', () {
    final german = releaseNoteFileOf('1.9.0.md')!;
    expect(german.version.name, '1.9.0');
    expect(german.german, isTrue);
    final english = releaseNoteFileOf('release-notes/1.10.2.en.md')!;
    expect(english.version.name, '1.10.2');
    expect(english.german, isFalse);
    for (final name in [
      'README.md',
      '1.9.md',
      '1.9.0.de.md',
      '1.9.0.EN.md',
      'v1.9.0.md',
      '1.9.0-beta.md',
      '1.9.0.txt',
      '1.9.0.md.bak',
    ]) {
      expect(releaseNoteFileOf(name), isNull, reason: name);
    }
  });

  group('releaseNotesFor', () {
    final files = {
      'release-notes/1.8.0.md': _note(version: '1.8.0', body: 'Alt'),
      'release-notes/1.8.0.en.md': _note(version: '1.8.0', body: 'Old'),
      'release-notes/1.10.0.md': _note(version: '1.10.0', body: 'Neu'),
      'release-notes/1.10.0.en.md': _note(version: '1.10.0', body: 'New'),
      'release-notes/1.9.0.md': _note(approved: false, body: 'Entwurf'),
      'release-notes/1.9.0.en.md': _note(approved: false, body: 'Draft'),
    };

    List<String> shown(
      Map<String, String> files, {
      bool german = true,
      bool drafts = false,
    }) => [
      for (final entry in releaseNotesFor(
        files,
        german: german,
        includeDrafts: drafts,
      ))
        '${entry.version.name} ${entry.body}${entry.draft ? ' (draft)' : ''}',
    ];

    test('production: approved versions only, newest first, by number', () {
      expect(shown(files), ['1.10.0 Neu', '1.8.0 Alt']);
      expect(shown(files, german: false), ['1.10.0 New', '1.8.0 Old']);
    });

    test('beta: drafts are listed and marked', () {
      expect(shown(files, drafts: true), [
        '1.10.0 Neu',
        '1.9.0 Entwurf (draft)',
        '1.8.0 Alt',
      ]);
    });

    test('both languages are approved together', () {
      final half = {
        'release-notes/1.9.0.md': _note(body: 'Deutsch'),
        'release-notes/1.9.0.en.md': _note(approved: false, body: 'English'),
      };
      expect(shown(half), isEmpty);
      expect(shown(half, drafts: true), ['1.9.0 Deutsch (draft)']);
      final alone = {'release-notes/1.9.0.md': _note(body: 'Deutsch')};
      expect(shown(alone), isEmpty);
      // A draft with one language still shows what there is.
      expect(shown(alone, german: false, drafts: true), [
        '1.9.0 Deutsch (draft)',
      ]);
    });

    test('broken files, foreign names and wrong versions are skipped', () {
      final mixed = {
        ...files,
        'release-notes/README.md': 'Hello',
        'release-notes/2.0.0.md': 'no head',
        'release-notes/2.0.0.en.md': _note(version: '2.0.0'),
        // Says another version than its name: never shown as 3.0.0.
        'release-notes/3.0.0.md': _note(version: '1.10.0'),
        'release-notes/3.0.0.en.md': _note(version: '1.10.0'),
      };
      expect(shown(mixed), ['1.10.0 Neu', '1.8.0 Alt']);
      expect(shown(mixed, drafts: true), [
        '2.0.0 ## Neu\n- Etwas Neues (draft)',
        '1.10.0 Neu',
        '1.9.0 Entwurf (draft)',
        '1.8.0 Alt',
      ]);
      expect(shown({}), isEmpty);
    });
  });

  group('releaseNotesProblems', () {
    test('a complete folder has none', () {
      expect(
        releaseNotesProblems({
          '1.9.0.md': _note(approved: false),
          '1.9.0.en.md': _note(approved: false),
          '1.8.0.md': _note(version: '1.8.0'),
          '1.8.0.en.md': _note(version: '1.8.0'),
        }),
        isEmpty,
      );
    });

    test('names every problem', () {
      final problems = releaseNotesProblems({
        'README.md': 'Hello',
        '1.9.0.md': _note(version: '1.8.0'),
        '1.9.0.en.md': 'no head',
        '1.7.0.md': _note(version: '1.7.0'),
        '1.6.0.en.md': _note(version: '1.6.0'),
        '1.5.0.md': _note(version: '1.5.0'),
        '1.5.0.en.md': _note(version: '1.5.0', approved: false),
      });
      expect(problems, [
        contains('README.md'),
        contains('1.9.0.md: the head says version 1.8.0'),
        contains('1.9.0.en.md: The file must start with a head'),
        contains('1.7.0.en.md is missing'),
        contains('1.6.0.md is missing'),
        contains('1.5.0: German and English are approved together'),
      ]);
    });
  });

  group('notes in a GitHub release', () {
    // The text `tool/release_notes.cjs` writes (see release_notes.test.cjs).
    const body =
        '## Was ist neu in Quizmo 1.9.0\n\n'
        '<!-- quizmo-notes:de -->\n## Neu\n- Etwas Neues\n<!-- /quizmo-notes:de -->\n\n'
        '<details>\n<summary>English</summary>\n\n'
        '<!-- quizmo-notes:en -->\n## New\n- Something new\n<!-- /quizmo-notes:en -->\n\n'
        '</details>\n\n---\n\n'
        'Downloads: Windows x64 Setup. <!-- quizmo-build: 143 -->\n';

    AppRelease release(String? body, {String tag = 'v1.9.0'}) =>
        AppRelease.listFromGitHub([
          {
            'tag_name': tag,
            'html_url': 'https://example.test/$tag',
            'prerelease': tag.endsWith('-beta'),
            'body': body,
          },
        ]).single;

    test('are read per language, next to the build marker', () {
      final found = release(body, tag: 'v1.9.0-beta');
      expect(found.version.build, 143);
      expect(found.notesFor(german: true), '## Neu\n- Etwas Neues');
      expect(found.notesFor(german: false), '## New\n- Something new');
    });

    test('fall back to the other language, and are absent in old releases', () {
      final german = release(
        '<!-- quizmo-notes:de -->\nNur Deutsch\n<!-- /quizmo-notes:de -->',
      );
      expect(german.notesFor(german: false), 'Nur Deutsch');
      for (final old in [
        null,
        '',
        'Downloads: Windows x64 Setup. <!-- quizmo-build: 99 -->',
        '<!-- quizmo-notes:de -->\n\n<!-- /quizmo-notes:de -->',
        '<!-- quizmo-notes:de -->\nopen',
      ]) {
        expect(release(old).notes, isEmpty, reason: '$old');
        expect(release(old).notesFor(german: true), isNull);
      }
    });
  });
}
