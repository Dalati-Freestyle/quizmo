/// The media store of the browser (#125): one IndexedDB entry per id with
/// the raw bytes (an `ArrayBuffer`), no Base64 and no single document that a
/// browser's string limit (about 512 MB in Chrome) could break.
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../core/data/media_store.dart';
import '../../core/data/quiz_repository.dart';

const String _databaseName = 'quizmo-media';
const String _objectStoreName = 'media';

final class IndexedDbMediaStore extends MediaStore {
  IndexedDbMediaStore();

  web.IDBDatabase? _database;
  bool _persistenceRequested = false;

  @override
  Future<Uint8List?> readRaw(String id) async {
    final database = await _open();
    final result = await _request(
      database
          .transaction(_objectStoreName.toJS, 'readonly')
          .objectStore(_objectStoreName)
          .get(id.toJS),
      'read',
    );
    if (result == null) return null;
    if (result.isA<JSArrayBuffer>()) {
      return (result as JSArrayBuffer).toDart.asUint8List();
    }
    if (result.isA<JSUint8Array>()) return (result as JSUint8Array).toDart;
    return null;
  }

  @override
  Future<void> writeRaw(String id, Uint8List bytes) async {
    final database = await _open();
    final transaction = database.transaction(
      _objectStoreName.toJS,
      'readwrite',
    );
    final done = _transaction(transaction);
    // A copy of exactly these bytes (the list may be a view on more).
    final buffer = Uint8List.fromList(bytes).buffer.toJS;
    transaction.objectStore(_objectStoreName).put(buffer, id.toJS);
    await done;
    unawaited(_requestPersistence());
  }

  @override
  Future<Set<String>> listIds() async {
    final database = await _open();
    final keys = await _request(
      database
          .transaction(_objectStoreName.toJS, 'readonly')
          .objectStore(_objectStoreName)
          .getAllKeys(),
      'read',
    );
    if (keys == null) return {};
    return {
      for (final key in (keys as JSArray<JSAny?>).toDart)
        if (key != null && key.typeofEquals('string')) (key as JSString).toDart,
    };
  }

  @override
  Future<void> deleteRaw(String id) async {
    final database = await _open();
    final transaction = database.transaction(
      _objectStoreName.toJS,
      'readwrite',
    );
    final done = _transaction(transaction);
    transaction.objectStore(_objectStoreName).delete(id.toJS);
    await done;
  }

  Future<web.IDBDatabase> _open() async {
    final existing = _database;
    if (existing != null) return existing;
    final completer = Completer<web.IDBDatabase>();
    final request = web.window.indexedDB.open(_databaseName, 1);
    request.onupgradeneeded = ((web.Event _) {
      final database = request.result as web.IDBDatabase;
      if (!database.objectStoreNames.contains(_objectStoreName)) {
        database.createObjectStore(_objectStoreName);
      }
    }).toJS;
    request.onsuccess = ((web.Event _) {
      completer.complete(request.result as web.IDBDatabase);
    }).toJS;
    request.onerror = ((web.Event event) {
      event.preventDefault();
      completer.completeError(_failure('opened', request.error));
    }).toJS;
    final database = await completer.future;
    database.onversionchange = ((web.Event _) {
      database.close();
      if (identical(_database, database)) _database = null;
    }).toJS;
    return _database = database;
  }

  Future<void> _requestPersistence() async {
    if (_persistenceRequested) return;
    _persistenceRequested = true;
    try {
      final storage = web.window.navigator.storage;
      if (!(await storage.persisted().toDart).toDart) {
        await storage.persist().toDart;
      }
    } on Object {
      // Best effort.
    }
  }
}

Future<JSAny?> _request(web.IDBRequest request, String action) {
  final completer = Completer<JSAny?>();
  request.onsuccess = ((web.Event _) => completer.complete(
    request.result,
  )).toJS;
  request.onerror = ((web.Event event) {
    event.preventDefault();
    completer.completeError(_failure(action, request.error));
  }).toJS;
  return completer.future;
}

Future<void> _transaction(web.IDBTransaction transaction) {
  final completer = Completer<void>();
  transaction.oncomplete = ((web.Event _) => completer.complete()).toJS;
  void fail(web.Event _) {
    if (!completer.isCompleted) {
      completer.completeError(_failure('saved', transaction.error));
    }
  }

  transaction.onerror = fail.toJS;
  transaction.onabort = fail.toJS;
  return completer.future;
}

QuizRepositoryException _failure(String action, web.DOMException? error) =>
    error?.name == 'QuotaExceededError'
    ? const QuizRepositoryException(
        'The media cannot be saved: the browser storage is full. Free up '
        'disk space, delete large quizzes or meme sets, or use the Quizmo app.',
      )
    : QuizRepositoryException(
        'The media cannot be $action in this browser '
        '(${error?.message ?? 'unknown error'}). Private windows and blocked '
        'site data prevent saving: allow site data for Quizmo or use the app.',
      );
