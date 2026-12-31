/// Browsers: Web Crypto holds the key and does not hand its bytes out, not
/// even to Quizmo or the developer tools; IndexedDB keeps that handle. So
/// Quizmo offers no way to copy the key out of a browser and pass it on. While
/// the device is unlocked the bytes are in the memory of the page once, and
/// whoever takes the browser's own files apart may find them there.
///
/// It does not help against a server that was taken over and delivers another
/// web app: that one may use the handle like Quizmo does.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../../core/crypto/library_key.dart';
import 'library_key_vault_contract.dart';

/// The vault of this browser.
LibraryKeyVault createLibraryKeyVault() => BrowserLibraryKeyVault();

extension type _HkdfParams._(JSObject _) implements JSObject {
  external factory _HkdfParams({
    String name,
    String hash,
    JSUint8Array salt,
    JSUint8Array info,
  });
}

extension type _Record._(JSObject _) implements JSObject {
  external factory _Record({
    web.CryptoKey key,
    String name,
    int newest,
    bool received,
  });

  external web.CryptoKey get key;
  external String get name;
  external int get newest;
  external bool get received;
}

/// [LibraryKeyVault] on Web Crypto and IndexedDB.
final class BrowserLibraryKeyVault implements LibraryKeyVault {
  /// Creates the vault; tests use another [databaseName].
  BrowserLibraryKeyVault({this.databaseName = 'quizmo-library-key-v1'});

  /// Name of the database.
  final String databaseName;

  static const _store = 'key';
  static const _entry = 'current';

  /// The handles of the keys this page got from here.
  static final _handles = Expando<web.CryptoKey>();

  LibraryKey _use(web.CryptoKey handle, String name) {
    final key = LibraryKey.unreadable((info) async {
      final bits = await web.window.crypto.subtle
          .deriveBits(
            _HkdfParams(
              name: 'HKDF',
              hash: 'SHA-256',
              salt: Uint8List(0).toJS,
              info: utf8.encode(info).toJS,
            ),
            handle,
            256,
          )
          .toDart;
      return bits.toDart.asUint8List();
    }, name: name);
    _handles[key] = handle;
    return key;
  }

  Future<JSAny?> _run(
    String mode,
    web.IDBRequest Function(web.IDBObjectStore store) action,
  ) async {
    final opening = web.window.indexedDB.open(databaseName, 1);
    final opened = Completer<web.IDBDatabase>();
    opening
      ..onupgradeneeded = ((web.Event _) {
        (opening.result as web.IDBDatabase).createObjectStore(_store);
      }).toJS
      ..onsuccess = ((web.Event _) {
        opened.complete(opening.result as web.IDBDatabase);
      }).toJS
      ..onerror = ((web.Event _) {
        opened.completeError(StateError('Cannot open the key store.'));
      }).toJS;
    final database = await opened.future;
    try {
      final transaction = database.transaction(_store.toJS, mode);
      final done = Completer<JSAny?>();
      final request = action(transaction.objectStore(_store));
      transaction
        ..oncomplete = ((web.Event _) {
          done.complete(request.result);
        }).toJS
        ..onabort = ((web.Event _) {
          done.completeError(StateError('The key store refused.'));
        }).toJS;
      return await done.future;
    } finally {
      database.close();
    }
  }

  @override
  Future<StoredLibraryKey?> read() async {
    final found = await _run('readonly', (store) => store.get(_entry.toJS));
    if (found == null) return null;
    final record = found as _Record;
    return (
      key: _use(record.key, record.name),
      newest: record.newest,
      received: record.received,
    );
  }

  @override
  Future<LibraryKey> write(StoredLibraryKey entry) async {
    final name = await entry.key.catalogBlock();
    final handle =
        _handles[entry.key] ??
        await web.window.crypto.subtle
            .importKey(
              'raw',
              entry.key.bytes.toJS,
              'HKDF'.toJS,
              // Never to be read again.
              false,
              ['deriveBits'.toJS].toJS,
            )
            .toDart;
    await _run(
      'readwrite',
      (store) => store.put(
        _Record(
          key: handle,
          name: name,
          newest: entry.newest,
          received: entry.received,
        ),
        _entry.toJS,
      ),
    );
    return _handles[entry.key] == null ? _use(handle, name) : entry.key;
  }

  @override
  Future<void> delete() async {
    await _run('readwrite', (store) => store.delete(_entry.toJS));
  }
}
