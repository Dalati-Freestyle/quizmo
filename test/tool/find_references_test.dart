/// The search for the uses of a symbol (#239): an answer that leaves
/// something out is worse than none.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/find_references.dart';

const _sources = {
  'lib/clock.dart': '''
class Clock {
  Clock({this.grace = 350});
  final int grace;
  int read() => grace;
}
class Watch {
  int read() => 0;
}
''',
  'lib/sound.dart': '''
import 'sound_app.dart'
    if (dart.library.js_interop) 'sound_web.dart';
final sound = openSound();
''',
  'lib/sound_app.dart': 'int openSound() => 1;\n',
  'lib/sound_web.dart': 'int openSound() => 2;\n',
  'test/clock_test.dart': '''
import '../lib/clock.dart';
// Größer: the grace of a clock.
final clock = Clock(grace: 100);
final watch = Watch().read();
final time = clock.read();
''',
};

void main() {
  test('reads names and spots', () {
    expect(
      Query.parse('Clock.read'),
      isA<NameQuery>().having((q) => q.word, 'word', 'read'),
    );
    expect(
      Query.parse(r'lib\clock.dart:3:grace'),
      isA<SpotQuery>()
          .having((q) => q.path, 'path', 'lib/clock.dart')
          .having((q) => q.line, 'line', 3),
    );
    expect(() => Query.parse('a b'), throwsFormatException);
  });

  test('a name means every declaration, a class narrows it down', () {
    expect(const NameQuery('read').matches('Clock.read'), isTrue);
    expect(const NameQuery('read').matches('Clock.spread'), isFalse);
    expect(const NameQuery('Clock.read').matches('Clock.read'), isTrue);
    expect(const NameQuery('Clock.read').matches('Watch.read'), isFalse);
  });

  test('only files that cannot declare a name are left out', () {
    for (final source in [
      'void read() {}',
      '  final List<int> read;',
      '  int? read, other;',
      '  Clock.read();',
      '  int get read => 1;',
      'enum E { read, write }',
    ]) {
      expect(mayDeclare(source, 'read'), isTrue, reason: source);
    }
    for (final source in [
      '// Use read here.',
      'clock.read();',
      'f(read: 1);',
      'f(read);',
      'spread();',
    ]) {
      expect(mayDeclare(source, 'read'), isFalse, reason: source);
    }
    for (final source in [
      'sealed class Clock {}',
      'extension type const Clock(int i) {}',
      'typedef Clock = int;',
      'typedef int Clock(int i);',
      'mixin Clock on Object {}',
    ]) {
      expect(mayDeclare(source, 'Clock'), isTrue, reason: source);
    }
    expect(mayDeclare('final Clock clock = Clock();', 'Clock'), isFalse);
  });

  test('knows the files chosen by platform', () {
    expect(platformVariants(_sources), [
      {'lib/sound_app.dart', 'lib/sound_web.dart'},
    ]);
  });

  test('answers with lines per file', () {
    expect(
      formatUses(
        (name: 'Clock.read', path: 'lib/clock.dart', line: 3, column: 6),
        {
          'test/b.dart': {12, 3},
          'lib/a.dart': {7},
        },
      ),
      'Clock.read  lib/clock.dart:4  (3 lines in 2 files)\n'
      '  lib/a.dart: 7\n'
      '  test/b.dart: 3, 12',
    );
  });

  test('the language server finds every use', () async {
    final folder = Directory.systemTemp.createTempSync('find_references');
    addTearDown(() => folder.deleteSync(recursive: true));
    File('${folder.path}/pubspec.yaml')
        .writeAsStringSync('name: sample\nenvironment:\n  sdk: ^3.0.0\n');
    for (final MapEntry(key: path, value: source) in _sources.entries) {
      File('${folder.path}/$path')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(source);
    }
    // The server names files by their real path (Windows shortens names).
    final server = await LanguageServer.start(
      folder.resolveSymbolicLinksSync(),
      dartProgram(),
    );
    try {
      Future<Map<String, Set<int>>> usesOf(String query) async {
        final found = await findDeclarations(
          server,
          Query.parse(query),
          _sources,
        );
        return findUses(server, found.single, _sources);
      }

      // The named argument counts, the other `read` does not.
      expect(await usesOf('Clock.grace'), {
        'lib/clock.dart': {2, 4},
        'test/clock_test.dart': {3},
      });
      expect(await usesOf('Clock.read'), {
        'test/clock_test.dart': {5},
      });
      // The server alone would answer "never used" for the web.
      expect(await usesOf('lib/sound_web.dart:1:openSound'), {
        'lib/sound.dart': {3},
      });
      expect(
        await findDeclarations(server, const NameQuery('read'), _sources),
        hasLength(2),
      );
    } finally {
      await server.stop();
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
