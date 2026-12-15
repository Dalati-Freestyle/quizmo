/// Patch notes for users (#151): one Markdown file per version and language
/// in `release-notes/` (`1.9.0.md` German, `1.9.0.en.md` English) with a small
/// head:
///
/// ```text
/// ---
/// version: 1.9.0
/// approved: false
/// approvedBy: Name        (optional)
/// ---
///
/// ## Neu
/// - …
/// ```
///
/// Only a human sets `approved: true`. The same rules are checked by the
/// release pipeline in `tool/release_notes.cjs`; keep both in step. Pure Dart.
library;

import 'app_release.dart';

/// Folder of the notes in the repository and, unchanged, in the app's assets.
const kReleaseNotesFolder = 'release-notes';

final _versionPattern = RegExp(r'^\d+\.\d+\.\d+$');
final _fileNamePattern = RegExp(r'^(\d+\.\d+\.\d+)(\.en)?\.md$');
final _headLine = RegExp(r'^([A-Za-z][A-Za-z0-9]*):(.*)$');

/// Words the release text keeps for itself: the update check reads the build
/// and the notes of a release from these markers.
const _reservedWords = ['quizmo-build', 'quizmo-notes'];

/// The notes of one version in one language.
final class ReleaseNote {
  const ReleaseNote({
    required this.version,
    required this.approved,
    required this.body,
    this.approvedBy,
  });

  /// Reads a notes file. Throws a [FormatException] that says what is wrong;
  /// nothing is ever guessed, and `approved` is only true for exactly `true`.
  factory ReleaseNote.parse(String source) {
    var text = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (text.startsWith('﻿')) text = text.substring(1);
    final lines = text.split('\n');
    if (lines.first.trimRight() != '---') {
      throw const FormatException(
        'The file must start with a head between two "---" lines.',
      );
    }
    final end = lines.indexWhere((line) => line.trimRight() == '---', 1);
    if (end < 0) {
      throw const FormatException('The head is not closed with "---".');
    }
    final head = <String, String>{};
    for (final line in lines.sublist(1, end)) {
      if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
      final match = _headLine.firstMatch(line);
      if (match == null) {
        throw FormatException('Head line is not "key: value": "$line".');
      }
      final key = match[1]!;
      if (!const {'version', 'approved', 'approvedBy'}.contains(key)) {
        throw FormatException('Unknown head entry "$key".');
      }
      if (head.containsKey(key)) {
        throw FormatException('Head entry "$key" appears twice.');
      }
      head[key] = match[2]!.trim();
    }
    final versionText = head['version'];
    if (versionText == null) {
      throw const FormatException('The head has no "version".');
    }
    final version = _versionPattern.hasMatch(versionText)
        ? AppVersion.tryParse(versionText)
        : null;
    if (version == null) {
      throw FormatException(
        '"version" must be MAJOR.MINOR.PATCH, not "$versionText".',
      );
    }
    final approved = switch (head['approved']) {
      'true' => true,
      'false' => false,
      null => throw const FormatException('The head has no "approved".'),
      final other => throw FormatException(
        '"approved" must be true or false, not "$other".',
      ),
    };
    final body = lines.sublist(end + 1).join('\n').trim();
    if (body.isEmpty) throw const FormatException('The notes are empty.');
    for (final word in _reservedWords) {
      if (body.contains(word)) {
        throw FormatException('The notes must not contain "$word".');
      }
    }
    final approvedBy = head['approvedBy'];
    return ReleaseNote(
      version: version,
      approved: approved,
      approvedBy: approvedBy == null || approvedBy.isEmpty ? null : approvedBy,
      body: body,
    );
  }

  /// [parse] without an exception: `null` for a broken file.
  static ReleaseNote? tryParse(String source) {
    try {
      return ReleaseNote.parse(source);
    } on FormatException {
      return null;
    }
  }

  final AppVersion version;

  /// Whether a human confirmed these notes; everything else is a draft.
  final bool approved;
  final String? approvedBy;

  /// The Markdown below the head.
  final String body;
}

/// Version and language a notes file states with its name (`1.9.0.md`,
/// `1.9.0.en.md`; folders in front are ignored), `null` for any other name.
({AppVersion version, bool german})? releaseNoteFileOf(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1);
  final match = _fileNamePattern.firstMatch(name);
  if (match == null) return null;
  return (version: AppVersion.tryParse(match[1]!)!, german: match[2] == null);
}

/// What the app shows for one version.
final class ReleaseNotesEntry {
  const ReleaseNotesEntry({
    required this.version,
    required this.body,
    required this.draft,
  });

  final AppVersion version;
  final String body;

  /// Not confirmed by a human in both languages (beta builds only).
  final bool draft;
}

/// The notes to list, newest version first, from the bundled [files] (path or
/// file name → content).
///
/// A version counts as approved only when both languages exist, are valid
/// and are approved; without [includeDrafts] (production builds) every other
/// version is left out. The text is German for [german] and English
/// otherwise; a draft with only one valid language shows that one. Broken
/// files and foreign names are skipped, never an error.
List<ReleaseNotesEntry> releaseNotesFor(
  Map<String, String> files, {
  required bool german,
  required bool includeDrafts,
}) {
  final byVersion = <String, ({ReleaseNote? german, ReleaseNote? english})>{};
  for (final entry in files.entries) {
    final file = releaseNoteFileOf(entry.key);
    if (file == null) continue;
    final note = ReleaseNote.tryParse(entry.value);
    if (note == null || !note.version.sameVersionAs(file.version)) continue;
    final known = byVersion[file.version.name];
    byVersion[file.version.name] = file.german
        ? (german: note, english: known?.english)
        : (german: known?.german, english: note);
  }
  final result = <ReleaseNotesEntry>[];
  for (final pair in byVersion.values) {
    final approved =
        (pair.german?.approved ?? false) && (pair.english?.approved ?? false);
    if (!approved && !includeDrafts) continue;
    final note = german
        ? pair.german ?? pair.english!
        : pair.english ?? pair.german!;
    result.add(
      ReleaseNotesEntry(
        version: note.version,
        body: note.body,
        draft: !approved,
      ),
    );
  }
  return result..sort((a, b) => b.version.compareTo(a.version));
}

/// Everything that is wrong with the notes folder as a whole, one sentence
/// per problem (empty when all is fine): foreign file names, broken files, a
/// version that differs from the file name, a missing second language and
/// languages that are not approved together.
List<String> releaseNotesProblems(Map<String, String> files) {
  final problems = <String>[];
  final notes = <String, Map<bool, ReleaseNote>>{};
  final seen = <String, Set<bool>>{};
  for (final entry in files.entries) {
    final name = entry.key.substring(entry.key.lastIndexOf('/') + 1);
    final file = releaseNoteFileOf(name);
    if (file == null) {
      problems.add(
        '$name: only <version>.md (German) and <version>.en.md (English) '
        'belong into $kReleaseNotesFolder/.',
      );
      continue;
    }
    (seen[file.version.name] ??= {}).add(file.german);
    final ReleaseNote note;
    try {
      note = ReleaseNote.parse(entry.value);
    } on FormatException catch (error) {
      problems.add('$name: ${error.message}');
      continue;
    }
    if (!note.version.sameVersionAs(file.version)) {
      problems.add(
        '$name: the head says version ${note.version.name}, the file name '
        '${file.version.name}.',
      );
      continue;
    }
    (notes[file.version.name] ??= {})[file.german] = note;
  }
  for (final entry in seen.entries) {
    final version = entry.key;
    if (!entry.value.contains(true)) {
      problems.add('$version: the German file $version.md is missing.');
    }
    if (!entry.value.contains(false)) {
      problems.add('$version: the English file $version.en.md is missing.');
    }
    final pair = notes[version];
    final germanNote = pair?[true];
    final englishNote = pair?[false];
    if (germanNote != null &&
        englishNote != null &&
        germanNote.approved != englishNote.approved) {
      problems.add(
        '$version: German and English are approved together, but only one '
        'of them says "approved: true".',
      );
    }
  }
  return problems;
}
