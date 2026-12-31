/// Self-paced play (#113): everybody plays a published quiz alone, at their
/// own time, until a deadline; then the leaderboard and the protocol open.
/// Pure Dart: the relay runs it and stores it, the host needs not be online.
///
/// Solutions never leave the relay before the deadline. One participation
/// per device (a random device key the browser keeps) and per name.
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../engine/scoring_rules.dart';
import '../models/models.dart';

String _hash(String value) => sha256.convert(utf8.encode(value)).toString();

String _secret() {
  final random = Random.secure();
  return [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// Extra seconds after a time limit for the trip to the relay.
const selfPacedGrace = Duration(seconds: 3);

/// Without a time limit a question waits at most this long.
const selfPacedMaxTime = Duration(minutes: 10);

final class SelfPacedAnswer {
  const SelfPacedAnswer({
    required this.questionId,
    required this.points,
    required this.accuracy,
    required this.elapsedMs,
    this.answer,
  });

  factory SelfPacedAnswer.fromJson(JsonMap json) => SelfPacedAnswer(
    questionId: json.readString('questionId'),
    points: json.readInt('points'),
    accuracy: (json['accuracy']! as num).toDouble(),
    elapsedMs: json.readInt('elapsedMs'),
    answer: switch (json.readObjectOrNull('answer')) {
      final value? => AnswerSubmission.fromJson(value),
      null => null,
    },
  );

  final String questionId;

  /// `null` when the time ran out.
  final AnswerSubmission? answer;
  final int points;
  final double accuracy;
  final int elapsedMs;

  JsonMap toJson() => {
    'questionId': questionId,
    'points': points,
    'accuracy': accuracy,
    'elapsedMs': elapsedMs,
    if (answer != null) 'answer': answer!.toJson(),
  };
}

final class SelfPacedParticipant {
  SelfPacedParticipant({
    required this.id,
    required this.name,
    required this.tokenHash,
    required this.deviceHash,
    this.index = 0,
    this.startedAt,
    List<SelfPacedAnswer>? answers,
  }) : answers = answers ?? [];

  factory SelfPacedParticipant.fromJson(JsonMap json) => SelfPacedParticipant(
    id: json.readString('id'),
    name: json.readString('name'),
    tokenHash: json.readString('tokenHash'),
    deviceHash: json.readString('deviceHash'),
    index: json.readInt('index'),
    startedAt: switch (json.readIntOrNull('startedAtMicros')) {
      final micros? => DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true),
      null => null,
    },
    answers: json.readList('answers', SelfPacedAnswer.fromJson),
  );

  final String id;
  final String name;
  final String tokenHash;
  final String deviceHash;

  /// The question on screen (index into the playable questions).
  int index;

  /// When the question on screen was first shown.
  DateTime? startedAt;
  final List<SelfPacedAnswer> answers;

  int get points => answers.fold(0, (total, a) => total + a.points);
  int get correct => answers.where((a) => a.accuracy >= 1).length;
  int get timeMs => answers.fold(0, (total, a) => total + a.elapsedMs);

  JsonMap toJson() => {
    'id': id,
    'name': name,
    'tokenHash': tokenHash,
    'deviceHash': deviceHash,
    'index': index,
    if (startedAt != null) 'startedAtMicros': startedAt!.microsecondsSinceEpoch,
    'answers': [for (final answer in answers) answer.toJson()],
  };
}

/// What [SelfPacedRun.current] tells a participant.
sealed class SelfPacedStep {
  const SelfPacedStep();
}

final class SelfPacedQuestion extends SelfPacedStep {
  const SelfPacedQuestion({
    required this.question,
    required this.number,
    required this.count,
    required this.endsAt,
  });

  /// Without its solution.
  final Question question;
  final int number;
  final int count;
  final DateTime endsAt;
}

final class SelfPacedDone extends SelfPacedStep {
  const SelfPacedDone({required this.points});
  final int points;
}

final class SelfPacedRun {
  SelfPacedRun({
    required this.id,
    required this.quiz,
    required this.deadline,
    required this.ownerKeyHash,
    required this.createdAt,
    Map<String, SelfPacedParticipant>? participants,
  }) : participants = participants ?? {};

  /// A new run of [quiz] until [deadline]; returns it and the owner key.
  static (SelfPacedRun, String) publish(
    Quiz quiz,
    DateTime deadline,
    DateTime now,
  ) {
    final ownerKey = _secret();
    return (
      SelfPacedRun(
        id: _secret().substring(0, 20),
        quiz: quiz,
        deadline: deadline,
        ownerKeyHash: _hash(ownerKey),
        createdAt: now,
      ),
      ownerKey,
    );
  }

  factory SelfPacedRun.fromJson(JsonMap json) => SelfPacedRun(
    id: json.readString('id'),
    quiz: Quiz.fromJson(json.readObject('quiz')),
    deadline: DateTime.fromMicrosecondsSinceEpoch(
      json.readInt('deadlineMicros'),
      isUtc: true,
    ),
    ownerKeyHash: json.readString('ownerKeyHash'),
    createdAt: DateTime.fromMicrosecondsSinceEpoch(
      json.readInt('createdAtMicros'),
      isUtc: true,
    ),
    participants: {
      for (final p in json.readList(
        'participants',
        SelfPacedParticipant.fromJson,
      ))
        p.id: p,
    },
  );

  final String id;
  final Quiz quiz;
  final DateTime deadline;
  final String ownerKeyHash;
  final DateTime createdAt;
  final Map<String, SelfPacedParticipant> participants;

  /// Questions that resolve without a host (no buzzer, no manual grading).
  late final List<Question> questions = [
    for (final question in quiz.questions)
      if (question.resolvesItself) question,
  ];

  bool isOver(DateTime now) => !now.isBefore(deadline);

  bool isOwner(String key) => _hash(key) == ownerKeyHash;

  /// Joins [name] with the device key [device]: returns participant id and
  /// token, or an error. The same device gets its participation back (with
  /// a new token), so a reload does not start over.
  ({String? id, String? token, String? error}) join(
    String rawName,
    String device,
    DateTime now,
  ) {
    if (isOver(now)) return (id: null, token: null, error: 'over');
    final name = cleanPlayerName(rawName);
    if (displayNameProblem(name) != null || name.isEmpty) {
      return (id: null, token: null, error: 'name');
    }
    final deviceHash = _hash(device);
    final token = _secret();
    for (final participant in participants.values) {
      if (participant.deviceHash == deviceHash) {
        participants[participant.id] = SelfPacedParticipant(
          id: participant.id,
          name: participant.name,
          tokenHash: _hash(token),
          deviceHash: deviceHash,
          index: participant.index,
          startedAt: participant.startedAt,
          answers: participant.answers,
        );
        return (id: participant.id, token: token, error: null);
      }
    }
    for (final participant in participants.values) {
      if (participant.name.toLowerCase() == name.toLowerCase()) {
        return (id: null, token: null, error: 'taken');
      }
    }
    if (participants.length >= 1000) {
      return (id: null, token: null, error: 'full');
    }
    final id = 'p${participants.length + 1}';
    participants[id] = SelfPacedParticipant(
      id: id,
      name: name,
      tokenHash: _hash(token),
      deviceHash: deviceHash,
    );
    return (id: id, token: token, error: null);
  }

  SelfPacedParticipant? participant(String id, String token) {
    final p = participants[id];
    return p != null && p.tokenHash == _hash(token) ? p : null;
  }

  Duration _limitOf(Question question) =>
      (question.hasTimeLimit ? question.timeLimit : selfPacedMaxTime) +
      selfPacedGrace;

  /// The question [p] has to answer now (starting its clock), or done.
  SelfPacedStep current(SelfPacedParticipant p, DateTime now) {
    _expire(p, now);
    if (p.index >= questions.length || isOver(now)) {
      return SelfPacedDone(points: p.points);
    }
    final question = questions[p.index];
    p.startedAt ??= now;
    return SelfPacedQuestion(
      question: question.redacted(),
      number: p.index + 1,
      count: questions.length,
      endsAt: p.startedAt!.add(_limitOf(question) - selfPacedGrace),
    );
  }

  /// Time is up for the question on screen: no answer, no points.
  void _expire(SelfPacedParticipant p, DateTime now) {
    while (p.index < questions.length && p.startedAt != null) {
      final question = questions[p.index];
      final elapsed = now.difference(p.startedAt!);
      if (elapsed <= _limitOf(question)) return;
      p.answers.add(
        SelfPacedAnswer(
          questionId: question.id,
          points: 0,
          accuracy: 0,
          elapsedMs: _limitOf(question).inMilliseconds,
        ),
      );
      p.index++;
      p.startedAt = null;
    }
  }

  /// Scores [answer] of [p] for the question on screen; `null` or an error.
  String? answer(
    SelfPacedParticipant p,
    AnswerSubmission answer,
    DateTime now,
  ) {
    if (isOver(now)) return 'over';
    _expire(p, now);
    if (p.index >= questions.length || p.startedAt == null) return 'done';
    final question = questions[p.index];
    if (answer.questionId != question.id || !question.accepts(answer)) {
      return 'invalid';
    }
    final elapsed = now.difference(p.startedAt!);
    final accuracy = question.accuracy(answer);
    final delta = evaluateAccuracy(
      question.scoringRule,
      ScoringContext(
        isCorrect: accuracy > 0,
        elapsed: elapsed,
        timeLimit: question.timeLimit,
        rank: 0,
      ),
      accuracy,
      penalty: quiz.format.wrongPenalty,
      total: p.points,
    );
    p.answers.add(
      SelfPacedAnswer(
        questionId: question.id,
        answer: answer.withPlayerId(p.id),
        points: delta.points,
        accuracy: accuracy,
        elapsedMs: elapsed.inMilliseconds,
      ),
    );
    p.index++;
    p.startedAt = null;
    return null;
  }

  /// Media [p] may load: of the questions up to the one on screen; after
  /// the deadline every medium (solutions included).
  bool mayLoad(SelfPacedParticipant? p, String assetId, DateTime now) {
    final visible = isOver(now)
        ? quiz.questions
        : p == null
        ? const <Question>[]
        : questions.take(p.index + 1);
    for (final question in visible) {
      final media = [
        ...question.media,
        for (final hint in question.hints) ...hint.media,
        if (isOver(now)) ...question.solutionMedia,
      ];
      if (media.any((m) => m.asset?.id == assetId)) return true;
    }
    return false;
  }

  /// Leaderboard and every answer with the solutions, after the deadline.
  JsonMap results() {
    final ranked = participants.values.toList()
      ..sort((a, b) {
        final byPoints = b.points.compareTo(a.points);
        return byPoints != 0 ? byPoints : a.timeMs.compareTo(b.timeMs);
      });
    return {
      'title': quiz.name,
      'leaderboard': [
        for (final p in ranked)
          {
            'name': p.name,
            'points': p.points,
            'correct': p.correct,
            'answered': p.answers.length,
            'timeMs': p.timeMs,
          },
      ],
      'questions': [
        for (final question in questions)
          {
            'question': question.forWire(reveal: true).toJson(),
            'answers': [
              for (final p in ranked)
                for (final a in p.answers)
                  if (a.questionId == question.id)
                    {
                      'name': p.name,
                      'points': a.points,
                      'accuracy': a.accuracy,
                      if (a.answer != null) 'answer': a.answer!.toJson(),
                    },
            ],
          },
      ],
    };
  }

  /// Progress for the owner before the deadline (no answers).
  JsonMap progress() => {
    'title': quiz.name,
    'participants': participants.length,
    'finished': participants.values
        .where((p) => p.index >= questions.length)
        .length,
  };

  JsonMap toJson() => {
    'id': id,
    'quiz': quiz.toJson(),
    'deadlineMicros': deadline.microsecondsSinceEpoch,
    'ownerKeyHash': ownerKeyHash,
    'createdAtMicros': createdAt.microsecondsSinceEpoch,
    'participants': [for (final p in participants.values) p.toJson()],
  };
}
