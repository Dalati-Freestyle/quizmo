/// Which files may touch the key of the fixed meme sets (#228). It must never
/// reach a log, an export, a link, a game or the server, so everything that
/// can see it stays in one place that can be read in full.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only the known files use the key of the fixed sets', () {
    const users = {
      'lib/core/data/meme_store_writer_io.dart',
      'lib/core/net/device_unlock.dart',
      'lib/core/net/meme_library_writer.dart',
      'lib/core/net/sealed_meme_store.dart',
      'lib/presentation/memes/server_library/device_unlock_dialogs.dart',
      'lib/presentation/memes/server_library/library_key_store.dart',
      'lib/presentation/memes/server_library/library_key_vault_app.dart',
      'lib/presentation/memes/server_library/library_key_vault_contract.dart',
      'lib/presentation/memes/server_library/library_key_vault_web.dart',
      'lib/presentation/memes/server_library/server_library.dart',
      'lib/presentation/memes/server_library/server_library_dialog.dart',
    };
    final found = <String>{};
    for (final root in ['lib', 'server/bin']) {
      for (final entry in Directory(root).listSync(recursive: true)) {
        if (entry is! File || !entry.path.endsWith('.dart')) continue;
        final path = entry.path.replaceAll(r'\', '/');
        final text = entry.readAsStringSync();
        if (text.contains("crypto/library_key.dart'")) found.add(path);
        // The text of a key is made in one place only.
        if (!path.endsWith('/library_key.dart')) {
          expect(text, isNot(contains("'QUIZMO-LIBRARY'")), reason: path);
        }
      }
    }
    expect(found, users);
  });

  test('a server never needs the key', () {
    final directive = RegExp(
      r"^(?:import|export|part)\s+'([^']+)'",
      multiLine: true,
    );
    final seen = <String>{};
    void follow(Uri file) {
      if (!seen.add(file.path)) return;
      for (final match in directive.allMatches(
        File.fromUri(file).readAsStringSync(),
      )) {
        final target = match[1]!;
        if (target.contains(':')) continue;
        follow(file.resolve(target));
      }
    }

    follow(File('lib/backend/internet_server.dart').absolute.uri);
    expect(seen.length, greaterThan(10));
    expect(seen.where((path) => path.contains('library_key')), isEmpty);
    expect(seen.where((path) => path.contains('device_unlock')), isEmpty);
  });
}
