/// Browsers: IndexedDB `quizmo-meme-stream`, one entry per picture (an
/// `ArrayBuffer`, stored on disk, not in the page's memory) plus the party
/// it belongs to and the sizes, so the oldest go first when it is full.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../core/net/meme_lan_store.dart';

/// Most bytes the cache keeps.
const int memePictureDiskBytes = 1536 * 1024 * 1024;

const _database = 'quizmo-meme-stream';
const _pictures = 'pictures';
const _meta = 'meta';

/// The disk cache of this device.
MemePictureDisk? createMemePictureDisk() => _IndexedDbDisk();

final class _IndexedDbDisk implements MemePictureDisk {
  web.IDBDatabase? _db;
  final _sizes = <String, int>{};
  int _bytes = 0;

  @override
  Future<void> open(String party) async {
    final db = await _open();
    _db = db;
    final stored = await _request(
      db
          .transaction(_meta.toJS, 'readonly')
          .objectStore(_meta)
          .get('party'.toJS),
    );
    final storedParty = stored != null && stored.typeofEquals('string')
        ? (stored as JSString).toDart
        : null;
    if (storedParty != party) {
      await clear();
      await _put(_meta, 'party', party.toJS);
      return;
    }
    final sizes = await _request(
      db
          .transaction(_meta.toJS, 'readonly')
          .objectStore(_meta)
          .get('sizes'.toJS),
    );
    _sizes.clear();
    _bytes = 0;
    if (sizes != null && sizes.typeofEquals('string')) {
      final decoded = jsonDecode((sizes as JSString).toDart);
      if (decoded is Map<String, Object?>) {
        for (final MapEntry(:key, :value) in decoded.entries) {
          if (value is int) {
            _sizes[key] = value;
            _bytes += value;
          }
        }
      }
    }
  }

  @override
  Future<Uint8List?> read(String id) async {
    final db = _db;
    if (db == null || !_sizes.containsKey(id)) return null;
    final result = await _request(
      db
          .transaction(_pictures.toJS, 'readonly')
          .objectStore(_pictures)
          .get(id.toJS),
    );
    if (result == null) return null;
    if (result.isA<JSArrayBuffer>()) {
      return (result as JSArrayBuffer).toDart.asUint8List();
    }
    if (result.isA<JSUint8Array>()) return (result as JSUint8Array).toDart;
    return null;
  }

  @override
  Future<void> write(String id, Uint8List bytes) async {
    final db = _db;
    if (db == null || _sizes.containsKey(id)) return;
    final drop = <String>[];
    while (_bytes + bytes.length > memePictureDiskBytes && _sizes.isNotEmpty) {
      final oldest = _sizes.keys.first;
      _bytes -= _sizes.remove(oldest)!;
      drop.add(oldest);
    }
    final transaction = db.transaction(
      [_pictures.toJS, _meta.toJS].toJS,
      'readwrite',
    );
    final done = _done(transaction);
    final store = transaction.objectStore(_pictures);
    for (final old in drop) {
      store.delete(old.toJS);
    }
    // A copy of exactly these bytes (the list may be a view on more).
    store.put(Uint8List.fromList(bytes).buffer.toJS, id.toJS);
    _sizes[id] = bytes.length;
    _bytes += bytes.length;
    transaction.objectStore(_meta).put(jsonEncode(_sizes).toJS, 'sizes'.toJS);
    try {
      await done;
    } on Object {
      // Full or blocked: the picture stays in memory only.
      _bytes -= _sizes.remove(id) ?? 0;
      rethrow;
    }
  }

  @override
  Future<void> clear() async {
    final db = _db ?? await _open();
    _db = db;
    _sizes.clear();
    _bytes = 0;
    final transaction = db.transaction(
      [_pictures.toJS, _meta.toJS].toJS,
      'readwrite',
    );
    final done = _done(transaction);
    transaction.objectStore(_pictures).clear();
    transaction.objectStore(_meta).clear();
    await done;
  }

  Future<void> _put(String store, String key, JSAny value) async {
    final transaction = _db!.transaction(store.toJS, 'readwrite');
    final done = _done(transaction);
    transaction.objectStore(store).put(value, key.toJS);
    await done;
  }

  Future<web.IDBDatabase> _open() async {
    final completer = Completer<web.IDBDatabase>();
    final request = web.window.indexedDB.open(_database, 1);
    request.onupgradeneeded = ((web.Event _) {
      final db = request.result as web.IDBDatabase;
      for (final name in [_pictures, _meta]) {
        if (!db.objectStoreNames.contains(name)) db.createObjectStore(name);
      }
    }).toJS;
    request.onsuccess = ((web.Event _) {
      completer.complete(request.result as web.IDBDatabase);
    }).toJS;
    request.onerror = ((web.Event event) {
      event.preventDefault();
      completer.completeError(
        StateError('IndexedDB: ${request.error?.message ?? 'blocked'}'),
      );
    }).toJS;
    return completer.future;
  }
}

Future<JSAny?> _request(web.IDBRequest request) {
  final completer = Completer<JSAny?>();
  request.onsuccess = ((web.Event _) => completer.complete(
    request.result,
  )).toJS;
  request.onerror = ((web.Event event) {
    event.preventDefault();
    completer.completeError(
      StateError('IndexedDB: ${request.error?.message ?? 'failed'}'),
    );
  }).toJS;
  return completer.future;
}

Future<void> _done(web.IDBTransaction transaction) {
  final completer = Completer<void>();
  transaction.oncomplete = ((web.Event _) => completer.complete()).toJS;
  void fail(web.Event event) {
    event.preventDefault();
    if (!completer.isCompleted) {
      completer.completeError(
        StateError('IndexedDB: ${transaction.error?.message ?? 'aborted'}'),
      );
    }
  }

  transaction.onerror = fail.toJS;
  transaction.onabort = fail.toJS;
  return completer.future;
}

/// Makes the numbers of the picture source readable for measurements
/// (`globalThis.quizmoMemeStats`).
void publishMemeStats(String json) =>
    globalContext.setProperty('quizmoMemeStats'.toJS, json.toJS);
