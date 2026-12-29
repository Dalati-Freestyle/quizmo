/// Keeps the documentation's internal links and referenced paths valid.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _documents = [
  'README.md',
  'README.de.md',
  'AGENTS.md',
  'docs/quiz-file-format.md',
  'docs/question-types-and-media.md',
  'docs/quality-check.md',
  'docs/table-import.md',
  'docs/ai-quiz-guide.md',
  'docs/ai-quiz-guide.en.md',
  'docs/hosting-guide.md',
  'docs/internet-hosting.md',
  'docs/developer-guide.md',
  'docs/platforms-and-modes.md',
  'deploy/README.md',
  for (final entity in Directory('docs/agents').listSync())
    if (entity is File) entity.path.replaceAll(r'\', '/'),
];

/// The two entry pages: their pictures are checked too, and both must offer
/// the same links.
const _readmes = ['README.md', 'README.de.md'];

/// GitHub style anchor of a heading.
String _anchor(String heading) => heading
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N} _-]', unicode: true), '')
    .replaceAll(' ', '-');

/// The anchors of the headings in [text] (fenced code is not a heading).
Set<String> _anchors(String text) {
  final withoutCode = text.replaceAll(
    RegExp(r'^```.*?^```', multiLine: true, dotAll: true),
    '',
  );
  return {
    for (final match in RegExp(
      r'^#{1,6} (.+)$',
      multiLine: true,
    ).allMatches(withoutCode))
      _anchor(match.group(1)!),
  };
}

/// Every link and picture target in [text]: Markdown `](target)` and the
/// HTML attributes `src="target"` / `href="target"`.
Iterable<String> _targets(String text) => [
  for (final match in RegExp(r'\]\(([^)\s]+)\)').allMatches(text))
    match.group(1)!,
  for (final match in RegExp(
    r'''(?:src|href)=["']([^"']+)["']''',
  ).allMatches(text))
    match.group(1)!,
];

void main() {
  for (final path in _documents) {
    test('links in $path resolve', () {
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: path);
      final text = file.readAsStringSync();
      final directory = File(path).parent.path;
      final anchors = _anchors(text);
      for (final target in _targets(text)) {
        if (target.startsWith('http') || target.startsWith('mailto:')) {
          continue;
        }
        if (target.startsWith('#')) {
          expect(
            anchors,
            contains(target.substring(1)),
            reason: '$path links to missing anchor $target',
          );
          continue;
        }
        final parts = target.split('#');
        final resolved = '$directory/${parts.first}';
        expect(
          File(resolved).existsSync() || Directory(resolved).existsSync(),
          isTrue,
          reason: '$path links to missing $target',
        );
        // An anchor in another Markdown document must exist there.
        if (parts.length > 1 && parts.first.endsWith('.md')) {
          expect(
            _anchors(File(resolved).readAsStringSync()),
            contains(parts[1]),
            reason: '$path links to missing anchor $target',
          );
        }
      }
    });
  }

  test('commands and files named in the README exist', () {
    for (final path in [
      'tool/bundle_web_client.dart',
      'tool/bump_version.ps1',
      'tool/generate_localizations.dart',
      'bin/server.dart',
      'server/pubspec.yaml',
      'deploy/compose.yaml',
      'deploy/Caddyfile',
      'deploy/Caddyfile.basic-auth',
      'deploy/.env.example',
      'docs/ai-quiz-guide.md',
      'docs/ai-quiz-guide.en.md',
    ]) {
      expect(File(path).existsSync(), isTrue, reason: path);
    }
  });

  test('both READMEs link each other and show the same pictures', () {
    final english = File('README.md').readAsStringSync();
    final german = File('README.de.md').readAsStringSync();
    expect(_targets(english), contains('README.de.md'));
    expect(_targets(german), contains('README.md'));
    Set<String> pictures(String text) => {
      for (final target in _targets(text))
        if (target.startsWith('docs/images/')) target,
    };
    expect(pictures(english), isNotEmpty);
    expect(pictures(german), pictures(english));
    // The same documents are reachable from both languages (the AI guides
    // are listed in both orders, so compare as sets).
    Set<String> local(String text) => {
      for (final target in _targets(text))
        if (!target.startsWith('http') &&
            !target.startsWith('#') &&
            !target.startsWith('README'))
          target,
    };
    expect(local(german), local(english));
  });

  test('README pictures are real, small PNG files that are all used', () {
    final used = {
      for (final path in _readmes)
        for (final target in _targets(File(path).readAsStringSync()))
          if (target.startsWith('docs/images/')) target,
    };
    for (final path in used) {
      final bytes = File(path).readAsBytesSync();
      expect(bytes.take(4), [0x89, 0x50, 0x4E, 0x47], reason: '$path: PNG');
      expect(
        bytes.length,
        lessThan(400 * 1024),
        reason: '$path must stay small',
      );
    }
    final stored = {
      for (final entity in Directory('docs/images').listSync())
        if (entity is File) entity.path.replaceAll(r'\', '/'),
    };
    expect(stored, used, reason: 'unused or missing pictures in docs/images');
  });

  test('downloads named in the README are built by the release workflow', () {
    final workflow = File('.github/workflows/release.yml').readAsStringSync();
    for (final suffix in [
      '-windows-x64-setup',
      '-windows-x64-portable.zip',
      '-android.apk',
      '-docker-linux-amd64.tar.gz',
      '-docker-deploy.zip',
    ]) {
      expect(workflow, contains(suffix), reason: 'release.yml: $suffix');
      for (final path in _readmes) {
        expect(
          File(path).readAsStringSync(),
          contains(suffix.replaceAll('-setup', '-setup.exe')),
          reason: '$path: $suffix',
        );
      }
    }
  });
}
