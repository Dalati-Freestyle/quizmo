/// Finds (and runs) the tests a change affects (#197):
///
/// ```text
/// dart run tool/affected_tests.dart            # lists them
/// dart run tool/affected_tests.dart --run      # runs them
/// dart run tool/affected_tests.dart --run --base <commit>
/// ```
///
/// Without `--base` it compares the working tree (also uncommitted and new
/// files) with the commit where the branch left `origin/develop`. Whatever it
/// cannot place with certainty leads to the whole suite, never to fewer tests.
library;

import 'dart:io';

/// One changed file.
final class Change {
  /// A change of [path]; [versionOnly] and [additive] see below.
  const Change(this.path, {this.versionOnly = false, this.additive = false});

  /// Path from the repository root, with forward slashes.
  final String path;

  /// `pubspec.yaml` in which nothing but the app's version line changed.
  final bool versionOnly;

  /// Lines were only added.
  final bool additive;
}

/// The tests to run: every one, or exactly [tests].
final class Selection {
  /// The whole suite because of [reason].
  const Selection.all(String this.reason) : tests = const [];

  /// Only [tests] (sorted paths, possibly none).
  const Selection.only(this.tests) : reason = null;

  /// Why everything runs; `null` for a selection.
  final String? reason;

  /// The selected test files.
  final List<String> tests;

  /// Whether the whole suite runs.
  bool get isAll => reason != null;
}

const _translations = 'lib/presentation/l10n/translations.g.dart';

/// Changes to these reach every test in a way no import shows.
const _everything = {
  'pubspec.lock',
  'test/flutter_test_config.dart',
  'dart_test.yaml',
};

/// Places no Flutter test can see unless it names the file; the analysis,
/// the builds and the node tests of the pipeline look after them.
final _inert = RegExp(
  r'^(docs|\.github|\.agents|\.claude|\.vscode|\.idea|deploy|release-notes|android|ios|macos|windows|linux|web|tool)/'
  r'|^lib/presentation/l10n/(de|en)\.json$' // compiled into translations.g.dart
  r'|^(Dockerfile|\.metadata|\.gitignore|\.dockerignore|analysis_options\.yaml|devtools_options\.yaml|skills-lock\.json|[^/]+\.md)$',
);

final _directive = RegExp(
  r'''^[ \t]*(?:import|export|part)\s+(?!of\b)[^;]*;''',
  multiLine: true,
);
final _quoted = RegExp(r"""'([^'\n]*)'|"([^"\n]*)"|'([^'\n]*)""");

/// The files the Dart file [path] with [source] imports, exports or includes
/// (every branch of a conditional import), as repository paths.
Set<String> dependenciesOf(String path, String source) {
  final result = <String>{};
  for (final directive in _directive.allMatches(source)) {
    for (final match in _quoted.allMatches(directive.group(0)!)) {
      final uri = match.group(1) ?? match.group(2) ?? '';
      if (!uri.endsWith('.dart')) continue;
      if (uri.startsWith('package:quizmo/')) {
        result.add('lib/${uri.substring('package:quizmo/'.length)}');
      } else if (!uri.contains(':')) {
        result.add(Uri.parse(path).resolve(uri).path);
      }
    }
  }
  return result;
}

/// Whether [source] names the file [path] in one of its strings: the path
/// itself, its end (asset keys), a folder above it, or a text with a variable
/// part whose beginning fits.
bool mentions(String source, String path) {
  final name = path.split('/').last;
  for (final match in _quoted.allMatches(source)) {
    final text = match.group(1) ?? match.group(2) ?? match.group(3)!;
    final dollar = text.indexOf(r'$');
    if (dollar >= 0) {
      final start = text.substring(0, dollar);
      if (start.contains('/') && path.startsWith(start)) return true;
      continue;
    }
    if (text.isEmpty) continue;
    if (text == path || text == name || path.endsWith('/$text')) return true;
    final folder = text.endsWith('/') ? text : '$text/';
    if (path.startsWith(folder)) return true;
  }
  return false;
}

/// The tests [changes] affect, given the [sources] of every Dart file of the
/// repository by path.
Selection selectTests(List<Change> changes, Map<String, String> sources) {
  // Who depends on a file, directly.
  final dependents = <String, Set<String>>{};
  for (final MapEntry(key: path, value: source) in sources.entries) {
    for (final dependency in dependenciesOf(path, source)) {
      (dependents[dependency] ??= {}).add(path);
    }
  }
  final affected = <String>{};
  void reach(String path) {
    final open = [path];
    while (open.isNotEmpty) {
      final next = open.removeLast();
      if (affected.add(next)) open.addAll(dependents[next] ?? const {});
    }
  }

  for (final change in changes) {
    final path = change.path;
    if (_everything.contains(path)) return Selection.all(path);
    if (path == 'pubspec.yaml' && !change.versionOnly) {
      return Selection.all(path);
    }
    // New texts only: the views that use them changed themselves. What is
    // left are the tests of the translations.
    if (path == _translations && change.additive) {
      affected.addAll(
        sources.keys.where((file) => file.contains('localization')),
      );
      continue;
    }
    if (path.endsWith('.dart')) {
      reach(path);
      // Tests that read sources as files, e.g. a whole folder.
      for (final MapEntry(key: file, value: source) in sources.entries) {
        if (file.startsWith('test/') && mentions(source, path)) reach(file);
      }
      continue;
    }
    final readers = [
      for (final MapEntry(key: file, value: source) in sources.entries)
        if (mentions(source, path)) file,
    ];
    if (readers.isEmpty && path != 'pubspec.yaml' && !_inert.hasMatch(path)) {
      return Selection.all(path);
    }
    readers.forEach(reach);
  }
  return Selection.only(
    [
      for (final file in affected)
        if (file.startsWith('test/') &&
            file.endsWith('_test.dart') &&
            sources.containsKey(file))
          file,
    ]..sort(),
  );
}

/// Whether the zero-context [diff] of `pubspec.yaml` only changes the line
/// with the app's version.
bool isVersionOnly(String diff) {
  final changed = diff
      .split('\n')
      .where(
        (line) =>
            (line.startsWith('+') && !line.startsWith('+++')) ||
            (line.startsWith('-') && !line.startsWith('---')),
      );
  return changed.isNotEmpty &&
      changed.every(
        (line) =>
            RegExp(r'^[+-]version: \d+\.\d+\.\d+\+\d+\s*$').hasMatch(line),
      );
}

String _git(List<String> arguments) {
  final result = Process.runSync('git', [
    '-c',
    'core.quotePath=false',
    ...arguments,
  ]);
  if (result.exitCode != 0) {
    throw ProcessException(
      'git',
      arguments,
      '${result.stderr}',
      result.exitCode,
    );
  }
  return result.stdout as String;
}

List<String> _lines(String text) => [
  for (final line in text.split('\n'))
    if (line.trim().isNotEmpty) line.trim(),
];

List<Change> _changesSince(String base) {
  // Without renames a moved file counts as deleted and added.
  final paths = {
    ..._lines(_git(['diff', '--no-renames', '--name-only', base])),
    ..._lines(_git(['ls-files', '--others', '--exclude-standard'])),
  };
  bool additive(String path) {
    final stat = _git(['diff', '--no-renames', '--numstat', base, '--', path]);
    return stat.split('\t').elementAtOrNull(1) == '0';
  }

  return [
    for (final path in paths)
      Change(
        path,
        versionOnly:
            path == 'pubspec.yaml' &&
            isVersionOnly(_git(['diff', '-U0', base, '--', path])),
        additive: path == _translations && additive(path),
      ),
  ];
}

Map<String, String> _dartSources() => {
  for (final folder in ['lib', 'test', 'tool', 'bin', 'server'])
    if (Directory(folder).existsSync())
      for (final file in Directory(folder).listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          file.path.replaceAll(r'\', '/'): file.readAsStringSync(),
};

/// The selection for the working tree against [base].
Selection _select(String? base) {
  try {
    final from = base == null || base.isEmpty
        ? _git(['merge-base', 'HEAD', 'origin/develop']).trim()
        : base;
    // A base that is no ancestor (rewritten history) proves nothing.
    _git(['merge-base', '--is-ancestor', from, 'HEAD']);
    return selectTests(_changesSince(from), _dartSources());
  } on ProcessException catch (error) {
    return Selection.all('cannot compare: ${error.message.trim()}');
  }
}

Future<int> _flutterTest(List<String> files) async {
  final process = await Process.start(
    'flutter',
    ['test', ...files],
    mode: ProcessStartMode.inheritStdio,
    runInShell: true,
  );
  return process.exitCode;
}

Future<void> main(List<String> arguments) async {
  final at = arguments.indexOf('--base');
  final selection = _select(
    at >= 0 && at + 1 < arguments.length ? arguments[at + 1] : null,
  );
  if (selection.isAll) {
    stdout.writeln('Whole suite (${selection.reason}).');
  } else {
    stdout.writeln('${selection.tests.length} affected test files:');
    selection.tests.forEach(stdout.writeln);
  }
  if (!arguments.contains('--run')) return;
  if (selection.isAll) exit(await _flutterTest(const []));
  // Windows limits a command to about 8000 characters.
  var code = 0;
  var part = <String>[];
  var length = 0;
  Future<void> flush() async {
    if (part.isEmpty) return;
    final result = await _flutterTest(part);
    if (result != 0) code = result;
    part = [];
    length = 0;
  }

  for (final file in selection.tests) {
    if (length + file.length > 6000) await flush();
    part.add(file);
    length += file.length + 1;
  }
  await flush();
  exit(code);
}
