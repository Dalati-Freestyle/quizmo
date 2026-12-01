/// The local question pool (#4): questions kept independently of any quiz,
/// with tags and difficulty, searchable and copied into quizzes.
library;

import 'dart:convert';

import 'package:equatable/equatable.dart';

import 'json.dart';
import 'markdown_text.dart';
import 'question.dart';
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
  });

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
  }) => PoolEntry(
    question: question ?? this.question,
    tags: tags ?? this.tags,
    difficulty: identical(difficulty, _unset)
        ? this.difficulty
        : difficulty as PoolDifficulty?,
    source: identical(source, _unset) ? this.source : source as String?,
    addedAt: addedAt,
  );

  JsonMap toJson() => {
    'question': question.toJson(),
    'tags': tags,
    if (difficulty != null) 'difficulty': difficulty!.name,
    if (source != null) 'source': source,
    'addedAtMicros': addedAt.microsecondsSinceEpoch,
  };

  @override
  List<Object?> get props => [question, tags, difficulty, source, addedAt];
}

const _unset = Object();

/// What to look for in the pool. Every set criterion must match.
final class PoolFilter extends Equatable {
  const PoolFilter({
    this.text = '',
    this.tags = const {},
    this.difficulties = const {},
    this.kinds = const {},
  });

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
      kinds.isEmpty;

  bool matches(PoolEntry entry) {
    final question = entry.question;
    if (kinds.isNotEmpty && !kinds.contains(question.kindLabel)) return false;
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
  }) => PoolFilter(
    text: text ?? this.text,
    tags: tags ?? this.tags,
    difficulties: difficulties ?? this.difficulties,
    kinds: kinds ?? this.kinds,
  );

  @override
  List<Object?> get props => [text, tags, difficulties, kinds];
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

/// [question] with the id [id], everything else unchanged.
Question questionWithId(Question question, String id) => question.id == id
    ? question
    : Question.fromJson({...question.toJson(), 'id': id});
