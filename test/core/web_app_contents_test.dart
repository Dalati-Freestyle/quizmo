/// What the web app must never contain (#228): anything that reads the key of
/// the fixed meme sets. A server delivers its web app itself; one that was
/// taken over could otherwise deliver one that sends the key to it.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the web app knows nothing of the key of the fixed sets', () {
    final directive = RegExp(
      r"^(?:import|export|part)\s+'([^']+)'((?:\s+if\s+\([^)]*\)\s+'[^']+')*)",
      multiLine: true,
    );
    final choice = RegExp(r"if\s+\(([^)]*)\)\s+'([^']+)'");
    final seen = <String>{};
    void follow(Uri file) {
      if (!seen.add(file.path)) return;
      for (final match in directive.allMatches(
        File.fromUri(file).readAsStringSync(),
      )) {
        // The first condition that holds in a browser wins.
        final target = choice
            .allMatches(match[2]!)
            .where((c) => c[1]!.contains('js_interop'))
            .map((c) => c[2]!)
            .followedBy([match[1]!])
            .first;
        final path = target.startsWith('package:quizmo/')
            ? target.replaceFirst('package:quizmo/', 'lib/')
            : null;
        if (path == null && target.contains(':')) continue;
        follow(path == null ? file.resolve(target) : Uri.file(path).absolute);
      }
    }

    follow(File('lib/main.dart').absolute.uri);
    bool has(String name) => seen.any((path) => path.endsWith(name));

    // The walk really covers the app and takes the variant of browsers.
    expect(seen.length, greaterThan(300));
    expect(has('/meme_server_access.dart'), isTrue);
    expect(has('/server_library_none.dart'), isTrue);
    for (final forbidden in [
      '/library_key.dart',
      '/sealed_meme_store.dart',
      '/server_library_app.dart',
      '/server_library_dialog.dart',
      '/library_key_store.dart',
      '/meme_store_writer_io.dart',
    ]) {
      expect(has(forbidden), isFalse, reason: forbidden);
    }
    for (final path in seen) {
      final text = File.fromUri(Uri(scheme: 'file', path: path));
      expect(
        text.readAsStringSync(),
        isNot(contains('QUIZMO-LIBRARY|')),
        reason: path,
      );
    }
  });
}

extension on Uri {
  Uri get absolute => File.fromUri(this).absolute.uri;
}
