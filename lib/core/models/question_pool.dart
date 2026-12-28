/// The local question pool (#4): questions kept independently of any quiz,
/// with tags and difficulty, searchable and copied into quizzes.
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:equatable/equatable.dart';

import 'json.dart';
import 'markdown_text.dart';
import 'question.dart';
import 'question_stats.dart';
import 'quiz.dart';
import 'quiz_format.dart';

/// How hard a pool question is.
enum PoolDifficulty {
  easy,
  medium,
  hard;

  static PoolDifficulty? fromName(String? name) =>
      values.where((value) => value.name == name).firstOrNull;

  /// Message key of the label.
  String get labelKey => switch (this) {
    easy => 'Einfach',
    medium => 'Mittel',
    hard => 'Schwer',
  };
}

/// One question of the pool with its metadata.
final class PoolEntry extends Equatable {
  const PoolEntry({
    required this.question,
    this.tags = const [],
    this.difficulty,
    this.source,
    required this.addedAt,
    int timesUsed = 0,
    this.origin,
    this.editedInPool = false,
    QuestionStats stats = const QuestionStats(),
    this.otherStats = const {},
    this.otherUses = const {},
  }) : ownStats = stats,
       ownUses = timesUsed;

  /// How the question fared in games of this device (#104) and, as far as a
  /// sync brought it, of others by device id (#222). Kept apart, so a repeated
  /// sync counts nothing twice.
  final QuestionStats ownStats;
  final Map<String, QuestionStats> otherStats;

  /// How the question fared in played games, all devices together.
  QuestionStats get stats =>
      otherStats.values.fold(ownStats, (sum, stats) => sum + stats);

  /// `quizId/questionId` of the quiz question this entry was synced from
  /// (`QuestionPool.syncFrom`); `null` for questions created in the pool.
  final String? origin;

  /// The question was changed in the pool: a later sync no longer replaces
  /// it with the quiz's version.
  final bool editedInPool;

  /// How often a copy went into a quiz (from the editor or a random quiz), on
  /// this device and on others by device id.
  final int ownUses;
  final Map<String, int> otherUses;
  int get timesUsed =>
      otherUses.values.fold(ownUses, (sum, uses) => sum + uses);

  /// An independent copy: changing it never changes a quiz, and copies taken
  /// into quizzes never change the pool.
  final Question question;

  /// Topics, lower case is not enforced but matching ignores case.
  final List<String> tags;
  final PoolDifficulty? difficulty;

  /// Name of the quiz the question came from, if any.
  final String? source;
  final DateTime addedAt;

  String get id => question.id;

  PoolEntry copyWith({
    Question? question,
    List<String>? tags,
    Object? difficulty = _unset,
    Object? source = _unset,
    int? timesUsed,
    Object? origin = _unset,
    bool? editedInPool,
    QuestionStats? stats,
    Map<String, QuestionStats>? otherStats,
    Map<String, int>? otherUses,
  }) => PoolEntry(
    stats: stats ?? ownStats,
    otherStats: otherStats ?? this.otherStats,
    otherUses: otherUses ?? this.otherUses,
    question: question ?? this.question,
    tags: tags ?? this.tags,
    difficulty: identical(difficulty, _unset)
        ? this.difficulty
        : difficulty as PoolDifficulty?,
    source: identical(source, _unset) ? this.source : source as String?,
    addedAt: addedAt,
    timesUsed: timesUsed ?? ownUses,
    origin: identical(origin, _unset) ? this.origin : origin as String?,
    editedInPool: editedInPool ?? this.editedInPool,
  );

  /// As the device called [device] sends it: what it counted under its id.
  PoolEntry sentFrom(String device) => copyWith(
    stats: const QuestionStats(),
    timesUsed: 0,
    otherStats: {...otherStats, if (!ownStats.isEmpty) device: ownStats},
    otherUses: {...otherUses, if (ownUses > 0) device: ownUses},
  );

  /// As the device called [device] reads it.
  PoolEntry receivedOn(String device) => copyWith(
    stats: otherStats[device] ?? const QuestionStats(),
    timesUsed: otherUses[device] ?? 0,
    otherStats: {...otherStats}..remove(device),
    otherUses: {...otherUses}..remove(device),
  );

  /// This entry with what [other] (received on this device) counted. The
  /// counts of one device only grow, so the larger ones are the newer ones.
  PoolEntry withCountsOf(PoolEntry other) => copyWith(
    stats: ownStats.newerOf(other.ownStats),
    timesUsed: max(ownUses, other.ownUses),
    otherStats: {
      ...otherStats,
      for (final MapEntry(key: id, value: stats) in other.otherStats.entries)
        id: otherStats[id]?.newerOf(stats) ?? stats,
    },
    otherUses: {
      ...otherUses,
      for (final MapEntry(key: id, value: uses) in other.otherUses.entries)
        id: max(otherUses[id] ?? 0, uses),
    },
  );

  JsonMap toJson() => {
    'question': question.toJson(),
    'tags': tags,
    if (difficulty != null) 'difficulty': difficulty!.name,
    if (source != null) 'source': source,
    'addedAtMicros': addedAt.microsecondsSinceEpoch,
    if (ownUses > 0) 'timesUsed': ownUses,
    if (otherUses.isNotEmpty) 'otherUses': otherUses,
    if (origin != null) 'origin': origin,
    if (editedInPool) 'editedInPool': true,
    if (!ownStats.isEmpty) 'stats': ownStats.toJson(),
    if (otherStats.isNotEmpty)
      'otherStats': {
        for (final entry in otherStats.entries) entry.key: entry.value.toJson(),
      },
  };

  @override
  List<Object?> get props => [
    question,
    tags,
    difficulty,
    source,
    addedAt,
    ownUses,
    otherUses,
    origin,
    editedInPool,
    ownStats,
    otherStats,
  ];
}

/// Metadata a pool entry may lack, for completing the pool (filter chips).
enum PoolGap {
  tags,
  difficulty,
  category;

  bool isMissingIn(PoolEntry entry) => switch (this) {
    tags => entry.tags.isEmpty,
    difficulty => entry.difficulty == null,
    category => entry.question.category?.trim().isEmpty ?? true,
  };

  /// Message key of the chip.
  String get labelKey => switch (this) {
    tags => 'Ohne Tags',
    difficulty => 'Ohne Schwierigkeit',
    category => 'Ohne Kategorie',
  };
}

const _unset = Object();

/// What to look for in the pool. Every set criterion must match.
final class PoolFilter extends Equatable {
  const PoolFilter({
    this.text = '',
    this.tags = const {},
    this.difficulties = const {},
    this.kinds = const {},
    this.missing = const {},
    this.liked,
  });

  /// Only questions with more thumbs up than down (`true`) or the other way
  /// round (`false`, #173).
  final bool? liked;

  /// The entry must lack all of these (e.g. no tags yet).
  final Set<PoolGap> missing;

  /// Words that must all appear in prompt, solution, category, tags or
  /// source (case insensitive).
  final String text;

  /// The entry must carry every tag.
  final Set<String> tags;

  /// The entry must have one of these difficulties (empty: any).
  final Set<PoolDifficulty> difficulties;

  /// Kind labels (`Question.kindLabel`) of which one must match (empty: any).
  final Set<String> kinds;

  bool get isEmpty =>
      text.trim().isEmpty &&
      tags.isEmpty &&
      difficulties.isEmpty &&
      kinds.isEmpty &&
      liked == null &&
      missing.isEmpty;

  bool matches(PoolEntry entry) {
    final question = entry.question;
    if (kinds.isNotEmpty && !kinds.contains(question.kindLabel)) return false;
    if (!missing.every((gap) => gap.isMissingIn(entry))) return false;
    if (liked case final liked?
        when !(liked ? entry.stats.isLiked : entry.stats.isDisliked)) {
      return false;
    }
    if (difficulties.isNotEmpty && !difficulties.contains(entry.difficulty)) {
      return false;
    }
    final own = {for (final tag in entry.tags) tag.toLowerCase()};
    if (!tags.every((tag) => own.contains(tag.toLowerCase()))) return false;
    final words = text.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((word) => word.isEmpty);
    if (words.isEmpty) return true;
    final haystack = [
      markdownToPlain(question.prompt),
      if (question.hasSolution) question.solutionLabel,
      question.category,
      ...entry.tags,
      ?entry.source,
    ].join('\n').toLowerCase();
    return words.every(haystack.contains);
  }

  PoolFilter copyWith({
    String? text,
    Set<String>? tags,
    Set<PoolDifficulty>? difficulties,
    Set<String>? kinds,
    Set<PoolGap>? missing,
    Object? liked = _unset,
  }) => PoolFilter(
    liked: identical(liked, _unset) ? this.liked : liked as bool?,
    text: text ?? this.text,
    tags: tags ?? this.tags,
    difficulties: difficulties ?? this.difficulties,
    kinds: kinds ?? this.kinds,
    missing: missing ?? this.missing,
  );

  @override
  List<Object?> get props => [text, tags, difficulties, kinds, missing, liked];
}

/// Thrown for a pool document that cannot be read.
final class QuestionPoolException implements Exception {
  const QuestionPoolException(this.message, {this.requiredSchemaVersion});
  final String message;

  /// Set when the document needs a newer Quizmo.
  final int? requiredSchemaVersion;

  @override
  String toString() => 'QuestionPoolException: $message';
}

/// The pool: entries in the order they were added.
final class QuestionPool extends Equatable {
  const QuestionPool([this.entries = const []]);

  static const formatTag = 'quizmo-question-pool';
  static const poolVersion = 1;

  final List<PoolEntry> entries;

  PoolEntry? operator [](String id) =>
      entries.where((entry) => entry.id == id).firstOrNull;

  /// All tags in the pool, sorted, without duplicates (ignoring case).
  List<String> get tags {
    final byKey = <String, String>{};
    for (final entry in entries) {
      for (final tag in entry.tags) {
        byKey.putIfAbsent(tag.toLowerCase(), () => tag);
      }
    }
    return byKey.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  List<PoolEntry> search(PoolFilter filter) => [
    for (final entry in entries)
      if (filter.matches(entry)) entry,
  ];

  /// Adds copies of [questions] with ids new to the pool ([createId]).
  QuestionPool addAll(
    Iterable<Question> questions, {
    required String Function() createId,
    required DateTime now,
    List<String> tags = const [],
    PoolDifficulty? difficulty,
    String? source,
  }) {
    final used = {for (final entry in entries) entry.id};
    return QuestionPool([
      ...entries,
      for (final question in questions)
        PoolEntry(
          question: questionWithId(question, _fresh(used, createId)),
          tags: tags,
          difficulty: difficulty,
          source: source,
          addedAt: now,
        ),
    ]);
  }

  /// Adds copies of [questions], each with its own tags and difficulty (a
  /// table import, #105), with ids new to the pool ([createId]).
  QuestionPool addEntries(
    Iterable<
      ({Question question, List<String> tags, PoolDifficulty? difficulty})
    >
    questions, {
    required String Function() createId,
    required DateTime now,
    String? source,
  }) {
    final used = {for (final entry in entries) entry.id};
    return QuestionPool([
      ...entries,
      for (final item in questions)
        PoolEntry(
          question: questionWithId(item.question, _fresh(used, createId)),
          tags: item.tags,
          difficulty: item.difficulty,
          source: source,
          addedAt: now,
        ),
    ]);
  }

  /// All categories of the pool's questions, sorted, each once.
  List<String> get categories {
    final byKey = <String, String>{};
    for (final entry in entries) {
      if (entry.question.category?.trim() case final category?
          when category.isNotEmpty) {
        byKey.putIfAbsent(category.toLowerCase(), () => category);
      }
    }
    return byKey.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// The pool with every question of [quizzes] (#4): a question not yet in
  /// the pool is added as a copy (its quiz as source), a question whose quiz
  /// version changed replaces the copy unless that was edited in the pool.
  /// Questions that are already in the pool with the same content (e.g. taken
  /// from it) are not added twice. Nothing is removed: deleting a quiz keeps
  /// its questions in the pool.
  ({QuestionPool pool, int added, int updated}) syncFrom(
    Iterable<Quiz> quizzes, {
    required String Function() createId,
    required DateTime now,
  }) {
    final result = [...entries];
    final used = {for (final entry in entries) entry.id};
    final byOrigin = <String, int>{
      for (final (index, entry) in entries.indexed) ?entry.origin: index,
    };
    final signatures = {
      for (final entry in entries) contentSignature(entry.question),
    };
    var added = 0;
    var updated = 0;
    for (final quiz in quizzes) {
      for (final question in quiz.questions) {
        final origin = '${quiz.id}/${question.id}';
        final signature = contentSignature(question);
        if (byOrigin[origin] case final index?) {
          final entry = result[index];
          if (!entry.editedInPool &&
              contentSignature(entry.question) != signature) {
            result[index] = entry.copyWith(
              question: questionWithId(question, entry.id),
              source: quiz.name,
            );
            signatures.add(signature);
            updated++;
          }
          continue;
        }
        if (!signatures.add(signature)) continue;
        byOrigin[origin] = result.length;
        result.add(
          PoolEntry(
            question: questionWithId(question, _fresh(used, createId)),
            source: quiz.name,
            origin: origin,
            addedAt: now,
          ),
        );
        added++;
      }
    }
    return (pool: QuestionPool(result), added: added, updated: updated);
  }

  /// The pool after a finished game of [quiz] (#104): its questions are
  /// synced first ([syncFrom]), then [stats] (quiz question id → statistics
  /// of the game) are added to the matching entries, found by origin or, for
  /// questions taken from the pool, by content.
  QuestionPool withGameStats(
    Quiz quiz,
    Map<String, QuestionStats> stats, {
    required String Function() createId,
    required DateTime now,
  }) {
    final synced = syncFrom([quiz], createId: createId, now: now).pool;
    final result = [...synced.entries];
    final byOrigin = <String, int>{
      for (final (index, entry) in result.indexed) ?entry.origin: index,
    };
    final bySignature = <String, int>{
      for (final (index, entry) in result.indexed)
        contentSignature(entry.question): index,
    };
    for (final question in quiz.questions) {
      final played = stats[question.id];
      if (played == null || played.isEmpty) continue;
      final index =
          byOrigin['${quiz.id}/${question.id}'] ??
          bySignature[contentSignature(question)];
      if (index == null) continue;
      result[index] = result[index].copyWith(
        stats: result[index].ownStats + played,
      );
    }
    return QuestionPool(result);
  }

  /// [question] without its id, as a fingerprint of its content.
  static String contentSignature(Question question) {
    final json = question.toJson()..remove('id');
    return sha256.convert(utf8.encode(jsonEncode(json))).toString();
  }

  /// Applies tags, difficulty and category to the entries [ids] (bulk
  /// completion): [addTags] are added to the existing ones, [difficulty] and
  /// [category] replace them when given.
  QuestionPool completeMetadata(
    Set<String> ids, {
    List<String> addTags = const [],
    PoolDifficulty? difficulty,
    String? category,
  }) => QuestionPool([
    for (final entry in entries)
      if (!ids.contains(entry.id))
        entry
      else
        entry.copyWith(
          tags: [
            ...entry.tags,
            for (final tag in addTags)
              if (!entry.tags.any(
                (own) => own.toLowerCase() == tag.toLowerCase(),
              ))
                tag,
          ],
          difficulty: difficulty ?? entry.difficulty,
          question: category == null
              ? entry.question
              : Question.fromJson({
                  ...entry.question.toJson(),
                  'category': category,
                }),
          editedInPool: category != null || entry.editedInPool,
        ),
  ]);

  /// Counts one more use of every entry in [ids] (copied into a quiz).
  QuestionPool markUsed(Iterable<String> ids) {
    final used = ids.toSet();
    return QuestionPool([
      for (final entry in entries)
        used.contains(entry.id)
            ? entry.copyWith(timesUsed: entry.ownUses + 1)
            : entry,
    ]);
  }

  /// Draws [plan] at random from the pool (#4, follow-up): first the
  /// questions per tag of [RandomQuizPlan.perTag], then the rest up to
  /// [RandomQuizPlan.count]. A question is never drawn twice. When the pool
  /// is too small, [RandomSelection.shortfalls] says where, instead of
  /// repeating questions.
  RandomSelection draw(RandomQuizPlan plan, Random random) {
    final candidates = [
      for (final entry in search(plan.filter))
        if ((!plan.onlyUnused || entry.timesUsed == 0) &&
            (!plan.needsSolution || fitsStandardQuiz(entry.question)))
          entry,
    ]..shuffle(random);
    final chosen = <PoolEntry>[];
    final shortfalls = <RandomShortfall>[];
    bool hasTag(PoolEntry entry, String tag) =>
        entry.tags.any((own) => own.toLowerCase() == tag.toLowerCase());
    for (final MapEntry(key: tag, value: wanted) in plan.perTag.entries) {
      if (wanted <= 0) continue;
      final available = [
        for (final entry in candidates)
          if (hasTag(entry, tag) && !chosen.contains(entry)) entry,
      ];
      chosen.addAll(available.take(wanted));
      if (available.length < wanted) {
        shortfalls.add(
          RandomShortfall(
            tag: tag,
            wanted: wanted,
            available: available.length,
          ),
        );
      }
    }
    final total = max(plan.count, chosen.length);
    for (final entry in candidates) {
      if (chosen.length >= total) break;
      if (!chosen.contains(entry)) chosen.add(entry);
    }
    if (chosen.length < plan.count) {
      shortfalls.add(
        RandomShortfall(wanted: plan.count, available: chosen.length),
      );
    }
    return RandomSelection(chosen, shortfalls);
  }

  QuestionPool replace(PoolEntry entry) => QuestionPool([
    for (final existing in entries)
      if (existing.id == entry.id) entry else existing,
  ]);

  QuestionPool remove(Set<String> ids) => QuestionPool([
    for (final entry in entries)
      if (!ids.contains(entry.id)) entry,
  ]);

  /// A second entry with the same content right after [id].
  QuestionPool duplicate(
    String id, {
    required String Function() createId,
    required DateTime now,
  }) {
    final used = {for (final entry in entries) entry.id};
    return QuestionPool([
      for (final entry in entries) ...[
        entry,
        if (entry.id == id)
          PoolEntry(
            question: questionWithId(entry.question, _fresh(used, createId)),
            tags: entry.tags,
            difficulty: entry.difficulty,
            source: entry.source,
            addedAt: now,
          ),
      ],
    ]);
  }

  /// Merges [other] (an imported pool): its entries get new ids where they
  /// collide, nothing in this pool is overwritten.
  QuestionPool merge(
    QuestionPool other, {
    required String Function() createId,
  }) {
    final used = {for (final entry in entries) entry.id};
    return QuestionPool([
      ...entries,
      for (final entry in other.entries)
        used.add(entry.id)
            ? entry
            : entry.copyWith(
                question: questionWithId(
                  entry.question,
                  _fresh(used, createId),
                ),
              ),
    ]);
  }

  /// Independent copies of [chosen] for a quiz that already holds
  /// [existingIds]: ids are kept unless they collide, media and scoring stay.
  static List<Question> copiesForQuiz(
    Iterable<PoolEntry> chosen,
    Set<String> existingIds, {
    required String Function() createId,
  }) {
    final used = {...existingIds};
    return [
      for (final entry in chosen)
        used.add(entry.id)
            ? questionWithId(entry.question, entry.id)
            : questionWithId(entry.question, _fresh(used, createId)),
    ];
  }

  static String _fresh(Set<String> used, String Function() createId) {
    var id = createId();
    while (!used.add(id)) {
      id = createId();
    }
    return id;
  }

  /// The pool document (`*.quizmo-pool.json` and the local store).
  JsonMap toJson() => {
    'format': formatTag,
    'poolVersion': poolVersion,
    'schemaVersion': Quiz.currentSchemaVersion,
    'entries': [for (final entry in entries) entry.toJson()],
  };

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// The pool without play statistics, e.g. for an export without them.
  QuestionPool withoutStats() => QuestionPool([
    for (final entry in entries)
      entry.copyWith(stats: const QuestionStats(), otherStats: const {}),
  ]);

  /// The pool for an exported file: the counts of every device as one.
  QuestionPool withJoinedCounts() => QuestionPool([
    for (final entry in entries)
      entry.copyWith(
        stats: entry.stats,
        timesUsed: entry.timesUsed,
        otherStats: const {},
        otherUses: const {},
      ),
  ]);

  /// Reads a pool document. Questions of older schemas go through the quiz
  /// importers, so the pool stays readable like every quiz file; documents of
  /// a newer Quizmo ask for an update. Nothing is guessed.
  static QuestionPool decode(String contents) {
    final Object? decoded;
    try {
      decoded = jsonDecode(contents);
    } on FormatException catch (error) {
      throw QuestionPoolException(
        'The pool file is not valid JSON: ${error.message}',
      );
    }
    if (decoded is! Map || decoded['format'] != formatTag) {
      throw const QuestionPoolException('This is not a Quizmo question pool.');
    }
    final json = Map<String, Object?>.from(decoded);
    final version = json['schemaVersion'];
    if (version is! int) {
      throw const QuestionPoolException(
        'A pool file must include an integer "schemaVersion".',
      );
    }
    if (version > Quiz.currentSchemaVersion) {
      throw QuestionPoolException(
        'This question pool was saved by a newer Quizmo (schema $version). '
        'Update Quizmo and try again.',
        requiredSchemaVersion: version,
      );
    }
    try {
      return QuestionPool([
        for (final raw in json.readList('entries', (value) => value))
          _entry(raw, version),
      ]);
    } on QuestionPoolException {
      rethrow;
    } on Object catch (error) {
      throw QuestionPoolException('The pool file is invalid: $error');
    }
  }

  static PoolEntry _entry(JsonMap json, int version) {
    final raw = json.readObject('question');
    return PoolEntry(
      question: version == Quiz.currentSchemaVersion
          ? Question.fromJson(raw)
          : _migrate(raw, version),
      tags: json['tags'] == null ? const [] : json.readStringList('tags'),
      difficulty: PoolDifficulty.fromName(json.readStringOrNull('difficulty')),
      source: json.readStringOrNull('source'),
      timesUsed: json.readIntOrNull('timesUsed') ?? 0,
      origin: json.readStringOrNull('origin'),
      editedInPool: json.readBool('editedInPool', orElse: false),
      stats: switch (json.readObjectOrNull('stats')) {
        final value? => QuestionStats.fromJson(value),
        null => const QuestionStats(),
      },
      otherUses: json['otherUses'] == null
          ? const {}
          : json.readIntMap('otherUses'),
      otherStats: {
        for (final entry
            in (json.readObjectOrNull('otherStats') ?? const {}).entries)
          entry.key: QuestionStats.fromJson(entry.value! as JsonMap),
      },
      addedAt: DateTime.fromMicrosecondsSinceEpoch(
        json.readInt('addedAtMicros'),
        isUtc: true,
      ),
    );
  }

  /// A question of schema [version], read through the quiz importer of that
  /// version (as a one-question quiz). A question without solution is only
  /// valid in Biggest Snowflake, so that is tried second.
  static Question _migrate(JsonMap question, int version) {
    Object? lastError;
    for (final format in [const StandardFormat(), const SnowflakeFormat()]) {
      try {
        return Quiz.fromJson({
          'schemaVersion': version,
          'id': 'pool',
          'name': 'Pool',
          'description': 'Pool',
          'category': 'Pool',
          'questions': [question],
          'teams': const [],
          if (format is SnowflakeFormat) 'format': format.toJson(),
          'createdAtMicros': 0,
          'updatedAtMicros': 0,
        }).questions.single;
      } on Object catch (error) {
        lastError = error;
      }
    }
    throw QuestionPoolException('A pool question cannot be read: $lastError');
  }

  @override
  List<Object?> get props => [entries];
}

/// Whether a standard quiz accepts [question] (a solution where one is
/// needed, valid content): what a random quiz may draw.
bool fitsStandardQuiz(Question question) => Quiz(
  id: 'check',
  name: 'Check',
  description: 'Check',
  category: 'Check',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  questions: [question],
).validationErrors().isEmpty;

/// [question] with the id [id], everything else unchanged.
Question questionWithId(Question question, String id) => question.id == id
    ? question
    : Question.fromJson({...question.toJson(), 'id': id});

/// What a random quiz should contain.
final class RandomQuizPlan {
  const RandomQuizPlan({
    required this.count,
    this.filter = const PoolFilter(),
    this.perTag = const {},
    this.onlyUnused = false,
    this.needsSolution = true,
  });

  /// Number of questions in total.
  final int count;

  /// Only questions matching it are drawn.
  final PoolFilter filter;

  /// Questions per tag (topic distribution); the rest is drawn freely.
  final Map<String, int> perTag;

  /// Leave out questions that went into a quiz before.
  final bool onlyUnused;

  /// Leave out questions a standard quiz would reject (e.g. no solution).
  final bool needsSolution;
}

/// Where a random quiz could not get what it asked for.
final class RandomShortfall extends Equatable {
  const RandomShortfall({
    this.tag,
    required this.wanted,
    required this.available,
  });

  /// The tag; `null` for the total.
  final String? tag;
  final int wanted;
  final int available;

  @override
  List<Object?> get props => [tag, wanted, available];
}

/// The drawn entries in quiz order and every shortfall.
final class RandomSelection {
  const RandomSelection(this.entries, this.shortfalls);
  final List<PoolEntry> entries;
  final List<RandomShortfall> shortfalls;
}
