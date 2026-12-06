/// Changes of a quiz that is edited together (#93). Deserialization
/// boundary: [CollabOp.fromJson] is the one place that maps wire tags.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/models.dart';

/// The quiz without its questions, as one comparable unit ("settings").
JsonMap quizSettingsOf(Quiz quiz) => quiz.toJson()
  ..remove('questions')
  ..remove('updatedAtMicros');

/// [value] without media bytes (the hash compares content, not transfer).
Object? _withoutData(Object? value) => switch (value) {
  final List<Object?> list => [for (final item in list) _withoutData(item)],
  final Map<String, Object?> map => {
    for (final entry in map.entries)
      if (!(entry.key == 'data' &&
          map['id'] is String &&
          map['mimeType'] is String))
        entry.key: _withoutData(entry.value),
  },
  _ => value,
};

/// Fingerprint of [quizSettingsOf], to tell concurrent setting changes apart.
String settingsHash(Quiz quiz) => sha256
    .convert(utf8.encode(jsonEncode(_withoutData(quizSettingsOf(quiz)))))
    .toString();

sealed class CollabOp {
  const CollabOp();

  JsonMap toJson();

  /// The question the change is about (needs its lock), if any.
  String? get questionId => null;

  static CollabOp fromJson(JsonMap json) => switch (json.readString('op')) {
    'replace' => ReplaceQuestionOp(
      Question.fromJson(json.readObject('question')),
    ),
    'insert' => InsertQuestionOp(
      json.readInt('index'),
      Question.fromJson(json.readObject('question')),
    ),
    'remove' => RemoveQuestionOp(json.readString('id')),
    'reorder' => ReorderQuestionsOp(json.readStringList('ids')),
    'settings' => ReplaceSettingsOp(
      settings: json.readObject('settings'),
      baseHash: json.readString('baseHash'),
    ),
    final unknown => throw JsonContractException('Unknown change "$unknown".'),
  };
}

final class ReplaceQuestionOp extends CollabOp {
  const ReplaceQuestionOp(this.question);
  final Question question;
  @override
  String get questionId => question.id;
  @override
  JsonMap toJson() => {'op': 'replace', 'question': question.toJson()};
}

final class InsertQuestionOp extends CollabOp {
  const InsertQuestionOp(this.index, this.question);
  final int index;
  final Question question;
  @override
  JsonMap toJson() => {
    'op': 'insert',
    'index': index,
    'question': question.toJson(),
  };
}

final class RemoveQuestionOp extends CollabOp {
  const RemoveQuestionOp(this.id);
  final String id;
  @override
  String get questionId => id;
  @override
  JsonMap toJson() => {'op': 'remove', 'id': id};
}

/// The order of the questions; ids the other side does not know (added or
/// removed meanwhile) are ignored or kept in place.
final class ReorderQuestionsOp extends CollabOp {
  const ReorderQuestionsOp(this.ids);
  final List<String> ids;
  @override
  JsonMap toJson() => {'op': 'reorder', 'ids': ids};
}

/// Everything but the questions (name, format, teams, jokers, slides, board).
/// [baseHash] is the [settingsHash] the change started from: when somebody
/// else changed the settings meanwhile, the change is refused, never
/// silently overwritten.
final class ReplaceSettingsOp extends CollabOp {
  const ReplaceSettingsOp({required this.settings, required this.baseHash});
  final JsonMap settings;
  final String baseHash;
  @override
  JsonMap toJson() => {
    'op': 'settings',
    'settings': settings,
    'baseHash': baseHash,
  };
}

/// The changes that turn [before] into [after].
List<CollabOp> diffQuiz(Quiz before, Quiz after) {
  final ops = <CollabOp>[];
  final old = {for (final q in before.questions) q.id: q};
  final now = {for (final q in after.questions) q.id: q};
  for (final id in old.keys) {
    if (!now.containsKey(id)) ops.add(RemoveQuestionOp(id));
  }
  for (final (index, question) in after.questions.indexed) {
    final earlier = old[question.id];
    if (earlier == null) {
      ops.add(InsertQuestionOp(index, question));
    } else if (earlier != question) {
      ops.add(ReplaceQuestionOp(question));
    }
  }
  final keptBefore = [
    for (final q in before.questions)
      if (now.containsKey(q.id)) q.id,
  ];
  final keptAfter = [
    for (final q in after.questions)
      if (old.containsKey(q.id)) q.id,
  ];
  if (keptBefore.join('\n') != keptAfter.join('\n')) {
    ops.add(ReorderQuestionsOp([for (final q in after.questions) q.id]));
  }
  if (settingsHash(before) != settingsHash(after)) {
    ops.add(
      ReplaceSettingsOp(
        settings: quizSettingsOf(after),
        baseHash: settingsHash(before),
      ),
    );
  }
  return ops;
}

/// [quiz] with [op] applied, or a reason why it cannot be.
({Quiz? quiz, String? refusal}) applyOp(Quiz quiz, CollabOp op) {
  final questions = [...quiz.questions];
  int indexOf(String id) => questions.indexWhere((q) => q.id == id);
  switch (op) {
    case ReplaceQuestionOp(:final question):
      final index = indexOf(question.id);
      if (index < 0) {
        return (quiz: null, refusal: 'Die Frage gibt es nicht mehr.');
      }
      questions[index] = question;
    case InsertQuestionOp(:final index, :final question):
      if (indexOf(question.id) >= 0) {
        return (quiz: null, refusal: 'Die Frage gibt es schon.');
      }
      questions.insert(index.clamp(0, questions.length), question);
    case RemoveQuestionOp(:final id):
      final index = indexOf(id);
      if (index < 0) return (quiz: quiz, refusal: null);
      questions.removeAt(index);
    case ReorderQuestionsOp(:final ids):
      final byId = {for (final q in questions) q.id: q};
      final ordered = [
        for (final id in ids) ?byId.remove(id),
        ...questions.where((q) => byId.containsKey(q.id)),
      ];
      questions
        ..clear()
        ..addAll(ordered);
    case ReplaceSettingsOp(:final settings, :final baseHash):
      if (baseHash != settingsHash(quiz)) {
        return (
          quiz: null,
          refusal: 'Die Einstellungen wurden inzwischen von jemand anderem geändert.',
        );
      }
      try {
        final changed = Quiz.draftFromJson({
          ...settings,
          'questions': [for (final q in questions) q.toJson()],
          'id': quiz.id,
          'schemaVersion': Quiz.currentSchemaVersion,
          'updatedAtMicros': quiz.updatedAt.microsecondsSinceEpoch,
        });
        return (quiz: changed, refusal: null);
      } on Object catch (error) {
        return (quiz: null, refusal: 'Ungültige Einstellungen: $error');
      }
  }
  return (quiz: quiz.copyWith(questions: questions), refusal: null);
}
