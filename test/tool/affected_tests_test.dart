/// The choice of affected tests (#197): too few must never happen silently.
library;

import 'package:flutter_test/flutter_test.dart';

import '../../tool/affected_tests.dart';

const _sources = {
  'lib/a.dart': "import 'b.dart';\npart 'a_part.dart';\nclass A {}",
  'lib/a_part.dart': "part of 'a.dart';",
  'lib/b.dart': "export 'b_stub.dart'\n    if (dart.library.io) 'b_io.dart';",
  'lib/b_io.dart': '',
  'lib/b_stub.dart': '',
  'lib/lonely.dart': "const folder = 'release-notes';",
  'lib/presentation/l10n/translations.g.dart': '',
  'lib/view.dart': "import 'presentation/l10n/translations.g.dart';",
  'test/a_test.dart': "import 'package:quizmo/a.dart';\nvoid main() {}",
  'test/lonely_test.dart': "import 'package:quizmo/lonely.dart';",
  'test/view_test.dart': "import 'package:quizmo/view.dart';",
  'test/localization_test.dart': '',
  'test/fixture_test.dart': r"final f = File('test/fixtures/v$version.json'); final p = 'pubspec.yaml';",
  'test/scan_test.dart': "final f = Directory('lib/scanned');",
  'test/support/help.dart': '',
  'test/help_test.dart': "import 'support/help.dart';",
};

List<String> _tests(List<Change> changes) {
  final selection = selectTests(changes, _sources);
  expect(selection.reason, isNull);
  return selection.tests;
}

void main() {
  test('follows imports, parts, exports and conditional imports', () {
    for (final path in ['a', 'a_part', 'b', 'b_io', 'b_stub']) {
      expect(_tests([Change('lib/$path.dart')]), [
        'test/a_test.dart',
      ], reason: path);
    }
    expect(_tests([const Change('test/support/help.dart')]), [
      'test/help_test.dart',
    ]);
    expect(_tests([const Change('test/a_test.dart')]), ['test/a_test.dart']);
  });

  test('a deleted file still reaches its importers, not itself', () {
    expect(_tests([const Change('test/gone_test.dart')]), isEmpty);
  });

  test('finds tests that read a file, also through a folder or a variable', () {
    expect(_tests([const Change('test/fixtures/v12.json')]), [
      'test/fixture_test.dart',
    ]);
    expect(_tests([const Change('release-notes/1.0.0.md')]), [
      'test/lonely_test.dart',
    ]);
    expect(_tests([const Change('docs/other.md')]), isEmpty);
    expect(_tests([const Change('lib/scanned/x.dart')]), [
      'test/scan_test.dart',
    ]);
  });

  test('what it cannot place runs everything', () {
    for (final path in [
      'pubspec.yaml',
      'pubspec.lock',
      'test/flutter_test_config.dart',
      'assets/new/thing.bin',
      'unknown.cfg',
    ]) {
      expect(selectTests([Change(path)], _sources).isAll, isTrue, reason: path);
    }
  });

  test('a new version or new texts do not run everything', () {
    expect(_tests([const Change('pubspec.yaml', versionOnly: true)]), [
      'test/fixture_test.dart',
    ]);
    const texts = 'lib/presentation/l10n/translations.g.dart';
    expect(_tests([const Change(texts, additive: true)]), [
      'test/localization_test.dart',
    ]);
    expect(_tests([const Change(texts)]), ['test/view_test.dart']);
  });

  test('only the version line counts as a version change', () {
    const version =
        '--- a/pubspec.yaml\n+++ b/pubspec.yaml\n@@ -1 +1 @@\n'
        '-version: 1.9.0+155\n+version: 1.10.0+156\n';
    expect(isVersionOnly(version), isTrue);
    expect(isVersionOnly('$version+  http: ^2.0.0\n'), isFalse);
    expect(isVersionOnly(''), isFalse);
  });
}
