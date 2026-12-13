/// File backed storage for the local quiz library on `dart:io` platforms.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'background.dart';
import 'quiz_repository.dart';

/// Persists the library document as a file in [directory].
///
/// Platform key/value stores are unsuitable for libraries with embedded
/// media: Android's SharedPreferences (DataStore) pushes the whole document
/// through a platform channel into the Java heap, which fails for quizzes of a
/// few hundred megabytes. A file has no such limit.
///
/// Writes go to a pending file that is renamed over the library, so an
/// interrupted write never corrupts the stored quizzes. Until the first write,
/// [legacy] supplies the document of the previous storage location; it is
/// cleared once the file has been written.
final class FileQuizLibraryStore
    implements QuizLibraryStore, LegacyDocumentBackup {
  /// Creates a store whose directory is resolved lazily on first access.
  FileQuizLibraryStore(this._directory, {LegacyQuizLibrarySource? legacy})
    : _legacy = legacy;

  final Future<Directory> Function() _directory;
  final LegacyQuizLibrarySource? _legacy;

  Future<File> _file(String name) async =>
      File(p.join((await _directory()).path, name));

  @override
  Future<String?> read() async {
    final File file;
    try {
      file = await _file('library.json');
      // Decoding hundreds of megabytes of UTF-8 would stall the UI.
      if (await file.exists()) return await _readInBackground(file.path);
    } on FileSystemException catch (error) {
      throw QuizRepositoryException(
        'The local quiz library cannot be read: ${error.message}',
      );
    }
    return _legacy?.read();
  }

  /// Keeps the document with embedded media as `library.before-media.json`
  /// when the library moves to the media store (#125); never overwritten.
  @override
  Future<void> backupLegacy() async {
    try {
      final file = await _file('library.json');
      final backup = await _file('library.before-media.json');
      if (await file.exists() && !await backup.exists()) {
        await file.copy(backup.path);
      }
    } on FileSystemException {
      // Without a backup the migration still keeps the media and the index.
    }
  }

  @override
  Future<void> write(String contents) async {
    try {
      final directory = await _directory();
      await directory.create(recursive: true);
      final pending = p.join(directory.path, 'library.pending');
      await _writeInBackground(pending, contents);
      await File(pending).rename(p.join(directory.path, 'library.json'));
    } on FileSystemException catch (error) {
      throw QuizRepositoryException(
        'The local quiz library cannot be saved: ${error.message}. '
        'Check the free storage space.',
      );
    }
    try {
      await _legacy?.clear();
    } on Object {
      // The file is authoritative now; a stale legacy copy is only unused.
    }
  }

  // Static, so the closures capture nothing but their arguments.
  static Future<String> _readInBackground(String path) =>
      runInBackground(() => File(path).readAsStringSync());

  static Future<void> _writeInBackground(String path, String contents) =>
      runInBackground(
        () => File(path).writeAsStringSync(contents, flush: true),
      );
}
