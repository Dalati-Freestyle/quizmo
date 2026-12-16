/// Reads every file in `release-notes/` (#151): the patch notes for users
/// that ship in the app (settings → "Neuigkeiten") and head every GitHub
/// release.
///
/// The folder is bundled as it is (`- release-notes/` in `pubspec.yaml`), so
/// there is no copy that could drift; this test keeps the files readable,
/// complete in both languages and free of technical references. It never
/// asks for `approved: true`: only a human sets that, and the release
/// pipeline (`tool/release_notes.cjs`) is what stops an unapproved
/// production release.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/release_notes.dart';

/// The only sections, per language.
const _germanSections = ['Neu', 'Verbessert', 'Behoben'];
const _englishSections = ['New', 'Improved', 'Fixed'];

/// What does not belong into notes for users: ticket numbers, file paths and
/// file names of the sources, code.
final _technical = {
  'a ticket number': RegExp(r'#\d+'),
  'a source file': RegExp(r'\b[\w/-]+\.(dart|cjs|yml|yaml|json|ps1)\b'),
  'a source folder': RegExp(r'\b(lib|test|tool|docs)/'),
  'code': RegExp('`'),
};

void main() {
  final directory = Directory(kReleaseNotesFolder);
  final entities = directory.existsSync()
      ? directory.listSync()
      : const <FileSystemEntity>[];
  final files = {
    for (final file in entities.whereType<File>())
      file.uri.pathSegments.last: file.readAsStringSync(),
  };

  test('the folder exists, is flat and is bundled as it is', () {
    expect(directory.existsSync(), isTrue);
    // pubspec only bundles files directly inside a declared folder.
    expect(entities.whereType<Directory>(), isEmpty);
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains(RegExp(r'^    - release-notes/\r?$', multiLine: true)),
    );
  });

  test('every file is valid, named by its version and has both languages', () {
    expect(files, isNotEmpty);
    expect(releaseNotesProblems(files), isEmpty);
  });

  for (final MapEntry(key: name, value: source) in files.entries) {
    test('$name reads like notes for users', () {
      final file = releaseNoteFileOf(name);
      expect(file, isNotNull, reason: 'unexpected file name');
      final note = ReleaseNote.parse(source);
      expect(note.version.name, file!.version.name);

      final sections = RegExp(
        r'^(#+) +(.+?)\s*$',
        multiLine: true,
      ).allMatches(note.body).toList();
      expect(sections, isNotEmpty, reason: 'no section');
      final allowed = file.german ? _germanSections : _englishSections;
      final titles = [for (final section in sections) section[2]!];
      for (final section in sections) {
        expect(section[1], '##', reason: 'sections are "## ${section[2]}"');
        expect(allowed, contains(section[2]));
      }
      // Each section once, in the order new, improved, fixed.
      expect(titles, [
        for (final title in allowed)
          if (titles.contains(title)) title,
      ]);
      expect(
        RegExp(r'^- \S', multiLine: true).hasMatch(note.body),
        isTrue,
        reason: 'no list entry',
      );
      for (final MapEntry(key: what, value: pattern) in _technical.entries) {
        expect(
          pattern.firstMatch(note.body)?.group(0),
          isNull,
          reason: 'notes for users must not contain $what',
        );
      }
    });
  }

  test('German and English say the same things', () {
    List<String> shape(String name) => [
      for (final line in ReleaseNote.parse(files[name]!).body.split('\n'))
        if (line.startsWith('## '))
          '${[..._germanSections, ..._englishSections].indexOf(line.substring(3).trim()) % 3}'
        else if (line.startsWith('- '))
          '-',
    ];
    for (final name in files.keys) {
      final file = releaseNoteFileOf(name);
      if (file == null || !file.german) continue;
      final english = '${file.version.name}.en.md';
      if (!files.containsKey(english)) continue;
      expect(shape(english), shape(name), reason: file.version.name);
    }
  });
}
