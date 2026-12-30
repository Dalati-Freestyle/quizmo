/// Persistence contracts for the local quiz library.
library;

import 'dart:convert';

import '../models/models.dart';
import 'background.dart';
import 'media_documents.dart';
import 'media_store.dart';
import 'sample_quiz.dart';

/// Describes an unavailable or malformed local quiz library.
final class QuizRepositoryException implements Exception {
  /// Creates an exception with a message suitable for the host UI.
  const QuizRepositoryException(this.message);

  /// Human-readable explanation of the repository failure.
  final String message;

  @override
  String toString() => 'QuizRepositoryException: $message';
}

/// Reads and writes the opaque document that backs a [QuizRepository].
abstract interface class QuizLibraryStore {
  /// Reads the complete persisted library, or `null` before its first write.
  Future<String?> read();

  /// Replaces the complete persisted library with [contents].
  Future<void> write(String contents);
}

/// Reads or clears the library document of an older storage location.
/// A store that can keep a copy of its current document before it is
/// replaced by an index document for the first time (#125).
abstract interface class LegacyDocumentBackup {
  /// Copies the current document aside (once; later calls do nothing).
  Future<void> backupLegacy();
}

/// Keeps the old document of [store] when the store supports it.
Future<void> backupLegacyDocument(QuizLibraryStore store) async {
  if (store is LegacyDocumentBackup) {
    await (store as LegacyDocumentBackup).backupLegacy();
  }
}

/// Media ids an index document in [store] references; empty for an old
/// document with embedded media (it references nothing in the store).
Future<Set<String>> referencedMediaOf(QuizLibraryStore store) async {
  final contents = await store.read();
  if (contents == null || !MediaDocuments.isIndex(contents)) return {};
  return MediaDocuments.referencedIds(jsonDecode(contents));
}

abstract interface class LegacyQuizLibrarySource {
  /// The previously persisted document, or `null` when there is none.
  Future<String?> read();

  /// Forgets the old document once the new location holds the library.
  Future<void> clear();
}

/// Stores and retrieves reusable quiz definitions.
abstract interface class QuizRepository {
  /// Loads every quiz in the local library in its saved order.
  ///
  /// Quizzes saved by a newer Quizmo version are not part of the result; see
  /// [newerSchemaVersion].
  Future<List<Quiz>> loadAll();

  /// The newest quiz schema in the library that this app cannot read, or
  /// `null` when every stored quiz is readable.
  ///
  /// Such quizzes were saved by a newer Quizmo version (e.g. a development
  /// build sharing the same storage). They are kept verbatim on every write
  /// so that the newer version still finds them.
  Future<int?> newerSchemaVersion();

  /// Creates or replaces [quiz] by its stable ID.
  Future<void> save(Quiz quiz);

  /// [save] for all of [quizzes] in one write: either all are stored or none.
  Future<void> saveAll(List<Quiz> quizzes);

  /// Deletes the quiz identified by [quizId].
  Future<void> delete(String quizId);

  /// Replaces unedited examples, preserving user quizzes and their stable IDs.
  Future<void> recreateExamples(DateTime timestamp);
}

/// A repository that answers both questions of the library page with one
/// read; the library may hold hundreds of quizzes (#216).
abstract interface class QuizLibrarySource implements QuizRepository {
  /// [loadAll] and [newerSchemaVersion] together.
  Future<({List<Quiz> quizzes, int? newerVersion})> loadLibrary();
}

/// Serializes a complete library through an injected [QuizLibraryStore].
final class PersistentQuizRepository implements QuizLibrarySource {
  /// Creates a repository backed by [store]; with [media] the library is an
  /// index document and its media live in the media store (#125).
  PersistentQuizRepository({required QuizLibraryStore store, MediaStore? media})
    : _store = store,
      _media = media;

  static const int _schemaVersion = 1;

  final QuizLibraryStore _store;
  final MediaStore? _media;

  @override
  Future<List<Quiz>> loadAll() async {
    return (await _read()).quizzes;
  }

  /// Ids of every medium the stored index references (for the clean-up).
  Future<Set<String>> referencedMedia() => referencedMediaOf(_store);

  /// Ids of the stored quizzes, without reading any media (#125).
  Future<Set<String>> quizIds() async {
    final contents = await _store.read();
    if (_media != null &&
        contents != null &&
        MediaDocuments.isIndex(contents)) {
      final raw = jsonDecode(contents) as Map<String, Object?>;
      return {
        for (final entry in raw['quizzes'] as List? ?? const []) ?_idOf(entry),
      };
    }
    return {for (final quiz in await loadAll()) quiz.id};
  }

  @override
  Future<({List<Quiz> quizzes, int? newerVersion})> loadLibrary() async {
    final library = await _read();
    return (quizzes: library.quizzes, newerVersion: _newest(library.newer));
  }

  @override
  Future<int?> newerSchemaVersion() async => _newest((await _read()).newer);

  static int? _newest(List<_NewerQuiz> newer) => newer.isEmpty
      ? null
      : newer.map((entry) => entry.version).reduce((a, b) => a > b ? a : b);

  Future<_Library> _read() async {
    final contents = await _store.read();
    if (contents == null || contents.trim().isEmpty) {
      return (
        quizzes: <Quiz>[],
        defaultIds: <String>{},
        newer: const <_NewerQuiz>[],
      );
    }
    final media = _media;
    if (media != null && MediaDocuments.isIndex(contents)) {
      try {
        return await MediaDocuments.decode(contents, media, _decodeLibrary);
      } on FormatException catch (error) {
        throw QuizRepositoryException(
          'The local quiz library contains invalid JSON: ${error.message}',
        );
      }
    }
    final library = await _decodeInBackground(contents);
    if (media != null) {
      // First start with the media store: move the media over and keep the
      // old document as a backup.
      await backupLegacyDocument(_store);
      await media.exclusive(
        () => _writeIndex(library.quizzes, library.defaultIds, library.newer),
      );
    }
    return library;
  }

  /// The raw index (quizzes as JSON), migrating an old document first.
  Future<JsonMap> _rawIndex() async {
    var contents = await _store.read();
    if (contents == null || contents.trim().isEmpty) {
      return {'quizzes': <Object?>[], 'defaultQuizIds': <Object?>[]};
    }
    if (!MediaDocuments.isIndex(contents)) {
      final library = await _decodeInBackground(contents);
      await backupLegacyDocument(_store);
      await _writeIndex(library.quizzes, library.defaultIds, library.newer);
      contents = (await _store.read())!;
    }
    return Map<String, Object?>.from(jsonDecode(contents) as Map);
  }

  Future<void> _writeIndex(
    List<Quiz> quizzes,
    Set<String> defaultIds,
    List<_NewerQuiz> newer,
  ) async {
    final media = _media!;
    final encoded = MediaDocuments.encode(
      () => {
        'schemaVersion': _schemaVersion,
        'quizzes': [
          ...quizzes.map((quiz) => quiz.toJson()),
          ...newer.map((entry) => entry.json),
        ],
        'defaultQuizIds': defaultIds.toList(),
      },
    );
    await media.writeAssets(encoded.media);
    await _store.write(encoded.document);
  }

  /// Changes the raw quiz list of the index: only [changed] are encoded (their
  /// new media written), every other quiz stays as stored JSON.
  Future<void> _spliceIndex({
    List<Quiz> changed = const [],
    String? removeId,
  }) async {
    final media = _media!;
    await media.exclusive(() async {
      final raw = await _rawIndex();
      final quizzes = [...(raw['quizzes'] as List? ?? const [])];
      final defaults = {...?(raw['defaultQuizIds'] as List?)?.cast<String>()};
      for (final quiz in changed) {
        final id = quiz.id;
        final index = quizzes.indexWhere((entry) => _idOf(entry) == id);
        final stored = index < 0 ? null : quizzes[index];
        if (stored is Map &&
            stored['schemaVersion'] is int &&
            (stored['schemaVersion'] as int) > Quiz.currentSchemaVersion) {
          throw QuizRepositoryException(
            'A newer version of Quizmo saved a quiz with the ID "$id". '
            'Update Quizmo to edit it.',
          );
        }
        final encoded = MediaDocuments.encode(quiz.toJson);
        await media.writeAssets(encoded.media);
        final json = jsonDecode(encoded.document) as Map<String, Object?>
          ..remove(MediaDocuments.marker);
        if (index < 0) {
          quizzes.add(json);
        } else {
          quizzes[index] = json;
        }
        defaults.remove(id);
      }
      if (removeId != null) {
        quizzes.removeWhere((entry) => _idOf(entry) == removeId);
        defaults.remove(removeId);
      }
      await _store.write(
        jsonEncode({
          MediaDocuments.marker: MediaDocuments.version,
          'schemaVersion': _schemaVersion,
          'quizzes': quizzes,
          'defaultQuizIds': defaults.toList(),
        }),
      );
    });
  }

  @override
  Future<void> save(Quiz quiz) => saveAll([quiz]);

  @override
  Future<void> saveAll(List<Quiz> changed) async {
    for (final quiz in changed) {
      quiz.validate();
    }
    if (changed.isEmpty) return;
    if (_media != null) return _spliceIndex(changed: changed);
    final library = await _read();
    final quizzes = [...library.quizzes];
    final defaultIds = library.defaultIds;
    for (final quiz in changed) {
      if (library.newer.any((entry) => _idOf(entry.json) == quiz.id)) {
        throw QuizRepositoryException(
          'A newer version of Quizmo saved a quiz with the ID "${quiz.id}". '
          'Update Quizmo to edit it.',
        );
      }
      final existingIndex = quizzes.indexWhere((item) => item.id == quiz.id);
      if (existingIndex < 0) {
        quizzes.add(quiz);
      } else {
        quizzes[existingIndex] = quiz;
      }
      defaultIds.remove(quiz.id);
    }
    await _write(quizzes, defaultIds, library.newer);
  }

  @override
  Future<void> delete(String quizId) async {
    if (_media != null) return _spliceIndex(removeId: quizId);
    final library = await _read();
    await _write(
      library.quizzes.where((quiz) => quiz.id != quizId).toList(),
      library.defaultIds..remove(quizId),
      library.newer,
    );
  }

  @override
  Future<void> recreateExamples(DateTime timestamp) async {
    final library = await _read();
    final replacement = _recreateExamples(
      library.quizzes,
      library.defaultIds,
      timestamp,
      reservedIds: {
        for (final entry in library.newer)
          if (_idOf(entry.json) case final String id) id,
      },
    );
    await _write(replacement.quizzes, replacement.defaultIds, library.newer);
  }

  Future<void> _write(
    List<Quiz> quizzes,
    Set<String> defaultIds,
    List<_NewerQuiz> newer,
  ) async {
    final media = _media;
    if (media != null) {
      return media.exclusive(() => _writeIndex(quizzes, defaultIds, newer));
    }
    await _store.write(await _encodeLibrary(quizzes, defaultIds, newer));
  }

  // Static, so the closure captures nothing but its arguments.
  static Future<String> _encodeLibrary(
    List<Quiz> quizzes,
    Set<String> defaultIds,
    List<_NewerQuiz> newer,
  ) => runInBackground(
    () => const JsonEncoder.withIndent('  ').convert({
      'schemaVersion': _schemaVersion,
      'quizzes': [
        ...quizzes.map((quiz) => quiz.toJson()),
        ...newer.map((entry) => entry.json),
      ],
      'defaultQuizIds': defaultIds.toList(),
    }),
  );
}

/// Keeps quizzes in memory for tests and ephemeral previews.
final class InMemoryQuizRepository implements QuizRepository {
  /// Creates a repository initialized with [initialQuizzes].
  InMemoryQuizRepository([Iterable<Quiz> initialQuizzes = const []])
    : _quizzes = List<Quiz>.from(initialQuizzes),
      _defaultIds = _legacyDefaultIds(initialQuizzes);

  final List<Quiz> _quizzes;
  final Set<String> _defaultIds;

  @override
  Future<List<Quiz>> loadAll() async => List.unmodifiable(_quizzes);

  @override
  Future<int?> newerSchemaVersion() async => null;

  @override
  Future<void> save(Quiz quiz) async {
    quiz.validate();
    _defaultIds.remove(quiz.id);
    final existingIndex = _quizzes.indexWhere((item) => item.id == quiz.id);
    if (existingIndex < 0) {
      _quizzes.add(quiz);
    } else {
      _quizzes[existingIndex] = quiz;
    }
  }

  @override
  Future<void> saveAll(List<Quiz> quizzes) async {
    for (final quiz in quizzes) {
      quiz.validate();
    }
    for (final quiz in quizzes) {
      await save(quiz);
    }
  }

  @override
  Future<void> delete(String quizId) async {
    _quizzes.removeWhere((quiz) => quiz.id == quizId);
    _defaultIds.remove(quizId);
  }

  @override
  Future<void> recreateExamples(DateTime timestamp) async {
    final replacement = _recreateExamples(_quizzes, _defaultIds, timestamp);
    _quizzes
      ..clear()
      ..addAll(replacement.quizzes);
    _defaultIds
      ..clear()
      ..addAll(replacement.defaultIds);
  }
}

String? _idOf(Object? json) => switch (json) {
  {'id': final String id} => id,
  _ => null,
};

/// Decodes the library document [contents] (in a background isolate on
/// `dart:io`; see `background.dart`).
Future<_Library> _decodeInBackground(String contents) =>
    runInBackground(() => _decodeLibrary(contents));

_Library _decodeLibrary(String contents) {
  try {
    final decoded = jsonDecode(contents);
    if (decoded is! Map) {
      throw const QuizRepositoryException(
        'The local quiz library is not a JSON object.',
      );
    }
    final json = Map<String, Object?>.from(decoded);
    final schemaVersion = json.readInt('schemaVersion');
    if (schemaVersion != PersistentQuizRepository._schemaVersion) {
      throw QuizRepositoryException(
        'Unsupported local library schemaVersion $schemaVersion. '
        'Expected ${PersistentQuizRepository._schemaVersion}.',
      );
    }
    final quizzes = <Quiz>[];
    final newer = <_NewerQuiz>[];
    for (final entry in json.readList('quizzes', (quiz) => quiz)) {
      try {
        quizzes.add(Quiz.fromJson(entry));
      } on QuizSchemaUpdateRequiredException catch (error) {
        // Written by a newer Quizmo: keep it untouched instead of rejecting
        // the whole library (older schemas are migrated by Quiz.fromJson).
        newer.add((version: error.requiredVersion, json: entry));
      }
    }
    final defaultIds = json.containsKey('defaultQuizIds')
        ? json.readStringList('defaultQuizIds').toSet()
        : _legacyDefaultIds(quizzes);
    return (
      quizzes: List<Quiz>.unmodifiable(quizzes),
      defaultIds: defaultIds,
      newer: newer,
    );
  } on QuizRepositoryException {
    rethrow;
  } on FormatException catch (error) {
    throw QuizRepositoryException(
      'The local quiz library contains invalid JSON: ${error.message}',
    );
  } on JsonContractException catch (error) {
    throw QuizRepositoryException(
      'The local quiz library is invalid: ${error.message}',
    );
  } on QuizValidationException catch (error) {
    throw QuizRepositoryException(
      'The local quiz library is invalid: ${error.messages.join(' ')}',
    );
  }
}

typedef _NewerQuiz = ({int version, Object? json});

typedef _Library = ({
  List<Quiz> quizzes,
  Set<String> defaultIds,
  List<_NewerQuiz> newer,
});

Set<String> _legacyDefaultIds(Iterable<Quiz> quizzes) => {
  for (final quiz in quizzes)
    if (const {
          'quiz-sample',
          'quiz-sample-jeopardy',
          'quiz-sample-poker',
        }.contains(quiz.id) &&
        quiz.createdAt == quiz.updatedAt)
      quiz.id,
};

({List<Quiz> quizzes, Set<String> defaultIds}) _recreateExamples(
  List<Quiz> quizzes,
  Set<String> defaultIds,
  DateTime timestamp, {
  Set<String> reservedIds = const {},
}) {
  final retained = quizzes
      .where((quiz) => !defaultIds.contains(quiz.id))
      .toList();
  final usedIds = {...retained.map((quiz) => quiz.id), ...reservedIds};
  final examples = <Quiz>[];
  for (final example in createSampleQuizzes(timestamp)) {
    var id = example.id;
    var suffix = 1;
    while (!usedIds.add(id)) {
      id = '${example.id}-${suffix++}';
    }
    examples.add(example.copyWith(id: id));
  }
  return (
    quizzes: [...retained, ...examples],
    defaultIds: examples.map((quiz) => quiz.id).toSet(),
  );
}
