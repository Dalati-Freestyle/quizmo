/// Version history and trash of the quiz library (#108).
///
/// Every save of a quiz in the editor adds a version (the last
/// [QuizHistory.maxVersions] are kept), deleted quizzes go to the trash
/// first. Media bytes are stored once per SHA-256 id and shared by all
/// versions and trashed quizzes, so a version costs no copy of its media.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../models/models.dart';
import 'media_documents.dart';
import 'media_store.dart';
import 'question_pool_repository.dart' show MemoryQuizLibraryStore;
import 'quiz_repository.dart';

/// What changed between two versions.
final class VersionChanges {
  const VersionChanges({
    this.changed = const [],
    this.added = const [],
    this.removed = const [],
    this.settings = false,
  });

  factory VersionChanges.fromJson(JsonMap json) => VersionChanges(
    changed: json.readStringList('changed'),
    added: json.readStringList('added'),
    removed: json.readStringList('removed'),
    settings: json.readBool('settings', orElse: false),
  );

  /// Short texts of the questions changed, added and removed.
  final List<String> changed;
  final List<String> added;
  final List<String> removed;

  /// Whether anything besides the questions changed (name, format, teams…).
  final bool settings;

  bool get isEmpty =>
      changed.isEmpty && added.isEmpty && removed.isEmpty && !settings;

  /// Compares [before] (`null`: first version) with [after].
  factory VersionChanges.between(Quiz? before, Quiz after) {
    String title(Question question) {
      final text = markdownToPlain(question.prompt).trim();
      return text.length <= 60 ? text : '${text.substring(0, 57)}…';
    }

    if (before == null) {
      return VersionChanges(
        added: [for (final question in after.questions) title(question)],
      );
    }
    final old = {for (final q in before.questions) q.id: q};
    final now = {for (final q in after.questions) q.id: q};
    JsonMap rest(Quiz quiz) => quiz.toJson()
      ..remove('questions')
      ..remove('updatedAtMicros');
    return VersionChanges(
      changed: [
        for (final question in after.questions)
          if (old[question.id] case final earlier? when earlier != question)
            title(question),
      ],
      added: [
        for (final question in after.questions)
          if (!old.containsKey(question.id)) title(question),
      ],
      removed: [
        for (final question in before.questions)
          if (!now.containsKey(question.id)) title(question),
      ],
      settings: jsonEncode(rest(before)) != jsonEncode(rest(after)),
    );
  }

  JsonMap toJson() => {
    'changed': changed,
    'added': added,
    'removed': removed,
    if (settings) 'settings': true,
  };
}

/// One saved state of a quiz.
final class QuizVersion {
  const QuizVersion({
    required this.at,
    required this.changes,
    required this.quizJson,
  });

  final DateTime at;
  final VersionChanges changes;

  /// The quiz without media bytes (see [QuizHistory.media]).
  final JsonMap quizJson;
}

/// A deleted quiz, restorable until the trash is emptied.
final class TrashedQuiz {
  const TrashedQuiz({
    required this.id,
    required this.name,
    required this.deletedAt,
    required this.quizJson,
  });

  final String id;
  final String name;
  final DateTime deletedAt;
  final JsonMap quizJson;
}

final class QuizHistory {
  const QuizHistory({
    this.versions = const {},
    this.trash = const [],
    this.media = const {},
  });

  static const formatTag = 'quizmo-quiz-history';
  static const maxVersions = 20;

  /// Versions per quiz id, oldest first.
  final Map<String, List<QuizVersion>> versions;

  /// Deleted quizzes, newest first.
  final List<TrashedQuiz> trash;

  /// Media bytes (Base64) by asset id, shared by versions and trash.
  final Map<String, MediaAsset> media;

  List<QuizVersion> versionsOf(String quizId) => versions[quizId] ?? const [];

  /// [quiz] as a new version, unless nothing changed since the last one.
  QuizHistory withVersion(Quiz quiz, DateTime now) {
    final list = [...versionsOf(quiz.id)];
    final media = {...this.media};
    final stripped = _strip(quiz, media);
    // Compared without bytes on both sides: stored versions keep their media
    // in the store until a restore (#125).
    final previous = list.isEmpty ? null : _comparable(list.last.quizJson);
    final changes = VersionChanges.between(previous, _comparable(stripped));
    if (previous != null && changes.isEmpty) return this;
    list.add(QuizVersion(at: now, changes: changes, quizJson: stripped));
    if (list.length > maxVersions) {
      list.removeRange(0, list.length - maxVersions);
    }
    return QuizHistory(
      versions: {...versions, quiz.id: list},
      trash: trash,
      media: media,
    )._pruned();
  }

  /// The quiz of [version], media bytes put back.
  Quiz restoreVersion(QuizVersion version) => _restore(version.quizJson);

  /// [quiz] moved to the trash.
  QuizHistory withTrashed(Quiz quiz, DateTime now) {
    final media = {...this.media};
    return QuizHistory(
      versions: versions,
      trash: [
        TrashedQuiz(
          id: quiz.id,
          name: quiz.name,
          deletedAt: now,
          quizJson: _strip(quiz, media),
        ),
        for (final entry in trash)
          if (entry.id != quiz.id) entry,
      ],
      media: media,
    );
  }

  Quiz restoreTrashed(TrashedQuiz entry) => _restore(entry.quizJson);

  /// Without the trashed quiz [id]; with [forget] also without its versions
  /// (deleted for good).
  QuizHistory withoutTrashed(String id, {bool forget = false}) => QuizHistory(
    versions: forget
        ? {
            for (final entry in versions.entries)
              if (entry.key != id) entry.key: entry.value,
          }
        : versions,
    trash: [
      for (final entry in trash)
        if (entry.id != id) entry,
    ],
    media: media,
  )._pruned();

  /// Deletes every trashed quiz and its versions for good.
  QuizHistory emptiedTrash() {
    var history = this;
    for (final entry in trash) {
      history = history.withoutTrashed(entry.id, forget: true);
    }
    return history;
  }

  /// The JSON of [quiz] with references instead of bytes; the assets with
  /// bytes go to [media] (no Base64 copy is made).
  JsonMap _strip(Quiz quiz, Map<String, MediaAsset> media) =>
      MediaAsset.collectInto((asset) => media[asset.id] = asset, quiz.toJson);

  /// The quiz of [json] for a comparison only: every medium stands in with
  /// an empty placeholder (ids decide what changed, never the bytes).
  static Quiz _comparable(JsonMap json) =>
      MediaAsset.provideFrom((_) => _placeholder, () => Quiz.fromJson(json));

  static final _placeholder = Uint8List(0);

  /// Ids of the media the quiz of [json] (a version or a trashed quiz)
  /// needs, so a repository can load them before a restore.
  static Set<String> mediaIdsOf(JsonMap json) {
    final ids = <String>{};
    _walk(json, (asset) {
      if (asset['id'] case final String id) ids.add(id);
      return asset;
    });
    return ids;
  }

  Quiz _restore(JsonMap json) => Quiz.fromJson(
    _walk(json, (asset) {
      final id = asset['id'];
      final stored = media[id];
      return asset['data'] == null && stored != null
          ? {...asset, 'data': stored.data}
          : asset;
    }) as JsonMap,
  );

  /// [value] with every media asset map (id, mimeType) passed through [map].
  static Object? _walk(Object? value, JsonMap Function(JsonMap asset) map) {
    if (value is List) {
      return [for (final item in value) _walk(item, map)];
    }
    if (value is Map<String, Object?>) {
      final walked = {
        for (final entry in value.entries) entry.key: _walk(entry.value, map),
      };
      final isAsset =
          walked['id'] is String &&
          walked['mimeType'] is String &&
          walked.length <= 4;
      return isAsset ? map(walked) : walked;
    }
    return value;
  }

  /// Without media no version or trashed quiz uses any more.
  QuizHistory _pruned() {
    final used = <String>{};
    void collect(Object? value) {
      if (value is List) {
        value.forEach(collect);
      } else if (value is Map<String, Object?>) {
        if (value['id'] case final String id when value['mimeType'] is String) {
          used.add(id);
        }
        value.values.forEach(collect);
      }
    }

    for (final list in versions.values) {
      for (final version in list) {
        collect(version.quizJson);
      }
    }
    for (final entry in trash) {
      collect(entry.quizJson);
    }
    return QuizHistory(
      versions: versions,
      trash: trash,
      media: {
        for (final entry in media.entries)
          if (used.contains(entry.key)) entry.key: entry.value,
      },
    );
  }

  JsonMap toJson() => {
    'format': formatTag,
    'versions': {
      for (final entry in versions.entries)
        entry.key: [
          for (final version in entry.value)
            {
              'atMicros': version.at.microsecondsSinceEpoch,
              'changes': version.changes.toJson(),
              'quiz': version.quizJson,
            },
        ],
    },
    'trash': [
      for (final entry in trash)
        {
          'id': entry.id,
          'name': entry.name,
          'deletedAtMicros': entry.deletedAt.microsecondsSinceEpoch,
          'quiz': entry.quizJson,
        },
    ],
    // Inside `MediaDocuments.encode` the bytes go to the media store.
    'media': {for (final asset in media.values) asset.id: asset.toJson()},
  };

  String encode() => jsonEncode(toJson());

  static QuizHistory decode(String contents) {
    final json = jsonDecode(contents) as JsonMap;
    if (json['format'] != formatTag) {
      throw const JsonContractException('Not a quiz history.');
    }
    DateTime time(JsonMap map, String key) =>
        DateTime.fromMicrosecondsSinceEpoch(map.readInt(key), isUtc: true);
    return QuizHistory(
      versions: {
        for (final entry in json.readObject('versions').entries)
          entry.key: [
            for (final raw in (entry.value! as List<Object?>).cast<JsonMap>())
              QuizVersion(
                at: time(raw, 'atMicros'),
                changes: VersionChanges.fromJson(raw.readObject('changes')),
                quizJson: raw.readObject('quiz'),
              ),
          ],
      },
      trash: json.readList(
        'trash',
        (raw) => TrashedQuiz(
          id: raw.readString('id'),
          name: raw.readString('name'),
          deletedAt: time(raw, 'deletedAtMicros'),
          quizJson: raw.readObject('quiz'),
        ),
      ),
      // Old documents embed the bytes, index documents (#125) only refer
      // to the media store; a provider zone may hand the bytes in.
      media: {
        for (final entry in json.readObject('media').entries)
          entry.key: MediaAsset.fromJson({
            ...(entry.value! as JsonMap),
            'id': entry.key,
          }),
      },
    );
  }
}

/// Stores the history in its own file or IndexedDB database.
final class QuizHistoryRepository {
  /// With [media] the history is an index document and its media live in
  /// the media store (#125); they are only read for a restore.
  QuizHistoryRepository(this._store, {MediaStore? media}) : _media = media;

  /// A history that lives in memory only (tests, browsers without storage).
  QuizHistoryRepository.memory()
    : _store = MemoryQuizLibraryStore(),
      _media = MemoryMediaStore();

  final QuizLibraryStore _store;
  final MediaStore? _media;

  /// The history; with the media store its media stay references until
  /// [restoreVersion] / [restoreTrashed] read them.
  Future<QuizHistory> load() async {
    final contents = await _store.read();
    if (contents == null || contents.trim().isEmpty) return const QuizHistory();
    final media = _media;
    if (media != null && MediaDocuments.isIndex(contents)) {
      return QuizHistory.decode(contents);
    }
    final history = await MediaDocuments.decodeLegacy(
      contents,
      QuizHistory.decode,
    );
    if (media != null) {
      await backupLegacyDocument(_store);
      await save(history);
    }
    return history;
  }

  Future<void> save(QuizHistory history) async {
    final media = _media;
    if (media == null) return _store.write(history.encode());
    await media.exclusive(() async {
      final encoded = MediaDocuments.encode(history.toJson);
      await media.writeAssets(encoded.media);
      await _store.write(encoded.document);
    });
  }

  /// Ids of every medium the stored index references (for the clean-up).
  Future<Set<String>> referencedMedia() => referencedMediaOf(_store);

  /// The quiz of [version] of [history] with its media bytes.
  Future<Quiz> restoreVersion(QuizHistory history, QuizVersion version) =>
      _withMedia(version.quizJson, () => history.restoreVersion(version));

  /// The trashed quiz [entry] of [history] with its media bytes.
  Future<Quiz> restoreTrashed(QuizHistory history, TrashedQuiz entry) =>
      _withMedia(entry.quizJson, () => history.restoreTrashed(entry));

  Future<Quiz> _withMedia(JsonMap json, Quiz Function() restore) async {
    final media = _media;
    if (media == null) return restore();
    final bytes = await media.readAll(QuizHistory.mediaIdsOf(json));
    return MediaAsset.provideFrom((id) => bytes[id], restore);
  }

  /// Loads, changes and stores the history in one go.
  Future<QuizHistory> update(QuizHistory Function(QuizHistory) change) async {
    final history = change(await load());
    await save(history);
    return history;
  }
}
