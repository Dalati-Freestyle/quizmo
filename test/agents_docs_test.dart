/// Keeps the rules for agents small and findable (#238): a short core in
/// `AGENTS.md` and one file per topic in `docs/agents/`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every session loads `AGENTS.md` completely, whatever it works on.
const _maxCoreBytes = 20 * 1000;

const _core = 'AGENTS.md';
const _topicFolder = 'docs/agents';

/// The text of [path] with plain line ends (a Windows checkout has CRLF).
String _read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

List<String> _topicFiles() => [
  for (final entity in Directory(_topicFolder).listSync())
    if (entity is File) entity.path.replaceAll(r'\', '/'),
]..sort();

void main() {
  test('AGENTS.md stays below 20 KB', () {
    expect(
      utf8.encode(_read(_core)).length,
      lessThanOrEqualTo(_maxCoreBytes),
      reason: 'Move details of a topic to its file in $_topicFolder.',
    );
  });

  test('the index names every topic file exactly once', () {
    final indexed = [
      for (final match in RegExp(
        r'^\|.*\]\((docs/agents/[^)#]+)\) \|$',
        multiLine: true,
      ).allMatches(_read(_core)))
        match.group(1)!,
    ]..sort();
    expect(_topicFiles(), isNotEmpty);
    expect(indexed, _topicFiles());
  });

  test('every topic file leads back to the core', () {
    for (final path in _topicFiles()) {
      expect(_read(path), contains('](../../AGENTS.md)'), reason: path);
    }
  });

  test('every rule and every heading stands in one place only', () {
    final seen = <String, String>{};
    for (final path in [_core, ..._topicFiles()]) {
      for (final line in _read(path).split('\n')) {
        if (!RegExp(r'^(#{2,} |\* |\d+\. )').hasMatch(line)) continue;
        final rule = line.replaceFirst(RegExp(r'^\S+ '), '').trim();
        expect(
          seen,
          isNot(contains(rule)),
          reason: '"$rule" stands in ${seen[rule]} and in $path.',
        );
        seen[rule] = path;
      }
    }
  });
}
