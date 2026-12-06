/// Version history and trash of the quiz library (#108).
///
/// Every save of a quiz in the editor adds a version (the last
/// [QuizHistory.maxVersions] are kept), deleted quizzes go to the trash
/// first. Media bytes are stored once per SHA-256 id and shared by all
/// versions and trashed quizzes, so a version costs no copy of its media.
library;

import 'dart:convert';

import '../models/models.dart';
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
    final previous = list.isEmpty ? null : restoreVersion(list.last);
    final changes = VersionChanges.between(previous, quiz);
    if (previous != null && changes.isEmpty) return this;
    final media = {...this.media};
    list.add(
      QuizVersion(at: now, changes: changes, quizJson: _strip(quiz, media)),
    );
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

  JsonMap _strip(Quiz quiz, Map<String, MediaAsset> media) =>
      _walk(quiz.toJson(), (asset) {
        final id = asset['id'];
        final data = asset['data'];
        if (id is String && data is String) {
          media[id] = MediaAsset(
            id: id,
            mimeType: asset['mimeType']! as String,
            data: data,
          );
          return {
            for (final entry in asset.entries)
              if (entry.key != 'data') entry.key: entry.value,
          };
        }
        return asset;
      }) as JsonMap;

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

  String encode() => jsonEncode({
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
    'media': {
      for (final asset in media.values)
        asset.id: {'mimeType': asset.mimeType, 'data': asset.data},
    },
  });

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
      media: {
        for (final entry in json.readObject('media').entries)
          entry.key: MediaAsset(
            id: entry.key,
            mimeType: (entry.value! as JsonMap).readString('mimeType'),
            data: (entry.value! as JsonMap).readString('data'),
          ),
      },
    );
  }
}

/// Stores the history in its own file or IndexedDB database.
final class QuizHistoryRepository {
  QuizHistoryRepository(this._store);

  /// A history that lives in memory only (tests, browsers without storage).
  QuizHistoryRepository.memory() : _store = MemoryQuizLibraryStore();

  final QuizLibraryStore _store;

  Future<QuizHistory> load() async {
    final contents = await _store.read();
    if (contents == null || contents.trim().isEmpty) return const QuizHistory();
    return QuizHistory.decode(contents);
  }

  Future<void> save(QuizHistory history) => _store.write(history.encode());

  /// Loads, changes and stores the history in one go.
  Future<QuizHistory> update(QuizHistory Function(QuizHistory) change) async {
    final history = change(await load());
    await save(history);
    return history;
  }
}
