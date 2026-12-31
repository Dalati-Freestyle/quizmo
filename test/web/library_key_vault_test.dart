/// Browser tests for the key of the fixed meme sets (#228).
///
/// Run with `flutter test --platform chrome test/web`.
@TestOn('browser')
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/crypto/device_code.dart';
import 'package:quizmo/core/crypto/library_key.dart';
import 'package:quizmo/core/net/device_unlock.dart';
import 'package:quizmo/presentation/memes/server_library/library_key_store.dart';
import 'package:quizmo/presentation/memes/server_library/library_key_vault_web.dart';

void main() {
  test('a browser works out the same number as an app', () async {
    // The value of `test/core/crypto/device_code_test.dart`.
    final code = DeviceCode(
      server: Uri.parse('https://quiz.example.com'),
      publicKey: Uint8List(32)..fillRange(0, 32, 1),
      key: Uint8List(32)..fillRange(0, 32, 2),
      device: 'A' * 22,
    );
    expect(await code.checkNumber(), '836 637 838 745 205');
  });

  test('a browser uses the key without being able to read it', () async {
    final name = 'quizmo-test-${DateTime.now().microsecondsSinceEpoch}';
    LibraryKeyStore open() =>
        LibraryKeyStore(BrowserLibraryKeyVault(databaseName: name));
    final key = LibraryKey.random();
    final store = open();
    expect(await store.load(), isNull);
    await store.save(key, received: true);
    await store.noteNewest((await store.load())!, 7);

    // After a reload of the page.
    final again = open();
    final kept = (await again.load())!;
    expect(again.newest, 7);
    expect(again.mayUnlockOthers, isFalse);
    expect(kept.readable, isFalse);
    expect(() => kept.text, throwsStateError);
    expect(() => kept.bytes, throwsStateError);

    // It opens what the operator's tool sealed, and names the same grants.
    expect(await kept.catalogBlock(), await key.catalogBlock());
    final asset = 'ab' * 32;
    expect(
      await kept.grantFor(asset, 'image/png'),
      await key.grantFor(asset, 'image/png'),
    );
    final id = await key.setBlock('x');
    final content = Uint8List.fromList(List.generate(5000, (i) => i % 251));
    expect(await kept.open(id, await key.seal(id, content)), content);

    // The key file of the same key keeps the newest number, another does not.
    expect(await again.isSame(key), isTrue);
    await again.save(key);
    expect(again.mayUnlockOthers, isTrue);
    expect(again.newest, 7);
    await again.noteNewest((await again.load())!, 9);
    await again.save(LibraryKey.random());
    expect(again.newest, 0);

    await again.save(null);
    expect(await open().load(), isNull);
  });

  test('a browser opens what was sealed for it', () async {
    final key = LibraryKey.random();
    final request = await DeviceUnlockRequest.create(
      Uri.parse('https://quiz.example.com'),
      inBrowser: true,
    );
    expect(await request.open(await sealForDevice(request.code, key)), key);
  });
}
