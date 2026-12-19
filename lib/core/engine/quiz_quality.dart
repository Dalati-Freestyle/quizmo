/// Quality check of a quiz before it is played (#5).
///
/// Pure Dart and read-only: [checkQuizQuality] turns a [Quiz] into findings
/// with a severity, a message and the affected part of the quiz. It never
/// changes the quiz.
///
/// * Blocking errors are everything `Quiz.validationIssues` reports (the one
///   validation used for saving and importing; nothing is checked twice)
///   plus a quiz that provably has nothing to play.
/// * Warnings are the rules of this file. They sit in exhaustive switches
///   over the sealed [Question], [QuizFormat], [Joker], [MediaAttachment]
///   and [DesignWarning] hierarchies, so a new kind or format must decide
///   what is checked for it. The rules are documented in
///   `docs/quality-check.md`; keep both in step.
///
/// Connections, devices and the integrity of media bytes are the business
/// of the tech check (`tech_check.dart`), not of this content check.
library;

import 'package:equatable/equatable.dart';

import '../models/joker.dart';
import '../models/markdown_text.dart';
import '../models/media_attachment.dart';
import '../models/question.dart';
import '../models/quiz.dart';
import '../models/quiz_design.dart';
import '../models/quiz_format.dart';
import '../models/quiz_part.dart';
import 'answer_evaluation.dart';

/// How serious a finding is.
enum QualitySeverity {
  /// The quiz cannot be played like this; the start is refused.
  error,

  /// Worth a look; the host may start anyway after confirming.
  warning,
}

/// One finding of the quality check.
final class QualityFinding extends Equatable {
  /// Creates a finding.
  const QualityFinding({
    required this.severity,
    required this.part,
    required this.message,
    this.arguments = const [],
  });

  /// Blocking error or warning.
  final QualitySeverity severity;

  /// The question or setting the finding concerns.
  final QuizPart part;

  /// Message key (localization catalog) explaining the finding; may contain
  /// `{0}` placeholders. A message of the model validation comes without
  /// [arguments] and is translated through its template.
  final String message;

  /// Values for the placeholders of [message].
  final List<Object> arguments;

  /// Whether the finding prevents the start.
  bool get isBlocking => severity == QualitySeverity.error;

  @override
  List<Object?> get props => [severity, part, message, arguments];
}

/// The result of one run of the check.
final class QualityReport extends Equatable {
  /// Creates a report; [findings] are sorted errors first.
  const QualityReport(this.findings);

  /// Every finding: the blocking errors first, each group in the order of
  /// the quiz (details, format, teams, questions, slides, jokers, design).
  final List<QualityFinding> findings;

  /// The findings that prevent the start.
  List<QualityFinding> get errors => [
    for (final finding in findings)
      if (finding.isBlocking) finding,
  ];

  /// The findings a host may confirm.
  List<QualityFinding> get warnings => [
    for (final finding in findings)
      if (!finding.isBlocking) finding,
  ];

  /// Whether nothing was found.
  bool get isClean => findings.isEmpty;

  /// Whether the quiz may be started (possibly after confirming warnings).
  bool get canStart => !findings.any((finding) => finding.isBlocking);

  @override
  List<Object?> get props => [findings];
}

/// What the device knows about a meme set (the quiz itself only stores a
/// reference).
final class MemeSetFacts {
  /// Creates the facts of the set [id].
  const MemeSetFacts({required this.id, required this.templates});

  /// Fixed id of the set.
  final String id;

  /// Number of templates the set holds here.
  final int templates;
}

/// Hard time limits below these values are reported, see [minimumAnswerTime].
abstract final class QualityLimits {
  /// A hard time limit above this is most likely a mistake.
  static const longestTimeLimit = Duration(minutes: 30);

  /// Shortest sensible time to caption a meme.
  static const memeWriteSeconds = 30;

  /// Shortest sensible time to rate one meme.
  static const memeVoteSeconds = 5;

  /// A target area from this share of the picture on makes nearly every
  /// answer right.
  static const pinAreaTooLarge = 0.9;

  /// A target area narrower or lower than this share of the picture is hard
  /// to hit without partial points.
  static const pinAreaTooSmall = 0.03;
}

/// The shortest hard time limit that still lets players answer [question].
///
/// Exhaustive on purpose: a new question kind has to state its own minimum.
Duration minimumAnswerTime(Question question) => Duration(
  seconds: switch (question) {
    MultipleChoiceQuestion() => 5,
    TrueFalseQuestion() => 5,
    BuzzerQuestion() => 5,
    ShortAnswerQuestion() => 10,
    EstimationQuestion() => 10,
    // Two seconds per item to move, three per pair to connect.
    OrderingQuestion(:final items) => _atLeast(10, 2 * items.length),
    MatchingQuestion(:final leftItems) => _atLeast(10, 3 * leftItems.length),
    LocationQuestion() => 15,
    ImagePinQuestion() => 10,
    // Drawing or taking a photo.
    CreativeQuestion() => 60,
  },
);

int _atLeast(int minimum, int value) => value < minimum ? minimum : value;

/// Checks [quiz] and returns every finding.
///
/// [memeSets] are the meme sets this device (or its server) can play, when
/// known; `null` skips the checks that need them.
QualityReport checkQuizQuality(Quiz quiz, {List<MemeSetFacts>? memeSets}) {
  final found = <QualityFinding>[];
  void error(
    QuizPart part,
    String message, [
    List<Object> arguments = const [],
  ]) => found.add(
    QualityFinding(
      severity: QualitySeverity.error,
      part: part,
      message: message,
      arguments: arguments,
    ),
  );
  void warn(
    QuizPart part,
    String message, [
    List<Object> arguments = const [],
  ]) => found.add(
    QualityFinding(
      severity: QualitySeverity.warning,
      part: part,
      message: message,
      arguments: arguments,
    ),
  );

  // 1. The model validation, unchanged: every violation blocks.
  for (final issue in quiz.validationIssues()) {
    error(issue.part, issue.message);
  }

  // 2. Format rules.
  final needsSolution = quiz.format is! SnowflakeFormat;
  const formatPart = QuizFormatPart();
  // Nothing to play: the game provably cannot run.
  void needsQuestions() {
    if (quiz.questions.isEmpty) {
      error(const QuizQuestionsPart(), 'Das Quiz hat noch keine Fragen.');
    }
  }

  switch (quiz.format) {
    case StandardFormat():
      needsQuestions();
    case SnowflakeFormat():
      // Kinds and solutions are the validation's business.
      needsQuestions();
    case PokerFormat(:final startingChips, :final minStake):
      needsQuestions();
      if (minStake > 0 && minStake == startingChips) {
        warn(
          formatPart,
          'Der Mindesteinsatz entspricht den Startchips: Jedes Team muss schon bei der ersten Frage alles setzen.',
        );
      }
    case KnockoutFormat(:final lives):
      needsQuestions();
      if (quiz.questions.isNotEmpty && lives > quiz.questions.length) {
        warn(
          formatPart,
          'Mit {0} Leben und {1} Fragen kann niemand ausscheiden.',
          [lives, quiz.questions.length],
        );
      }
    case JeopardyFormat(:final board):
      final placed = board.questionIds.toSet();
      if (!quiz.questions.any((question) => placed.contains(question.id))) {
        error(formatPart, 'Auf dem Jeopardy-Brett liegt keine Frage.');
      } else {
        for (final question in quiz.questions) {
          if (!placed.contains(question.id)) {
            warn(
              QuizQuestionPart(question.id),
              'Die Frage liegt nicht auf dem Jeopardy-Brett und wird nicht gespielt.',
            );
          }
        }
      }
    case final MemeFormat meme:
      // No questions: the sets and times are what can be checked.
      if (meme.writeSeconds > 0 &&
          meme.writeSeconds < QualityLimits.memeWriteSeconds) {
        warn(
          formatPart,
          'Nur {0} s zum Beschriften sind sehr knapp (empfohlen: mindestens {1} s).',
          [meme.writeSeconds, QualityLimits.memeWriteSeconds],
        );
      }
      if (meme.voteSeconds > 0 &&
          meme.voteSeconds < QualityLimits.memeVoteSeconds) {
        warn(
          formatPart,
          'Nur {0} s pro Bewertung sind sehr knapp (empfohlen: mindestens {1} s).',
          [meme.voteSeconds, QualityLimits.memeVoteSeconds],
        );
      }
      if (memeSets != null && meme.sets.isNotEmpty) {
        final known = {for (final set in memeSets) set.id: set};
        var templates = 0;
        var complete = true;
        for (final ref in meme.sets) {
          final facts = known[ref.id];
          if (facts == null) {
            complete = false;
            warn(
              formatPart,
              'Das Meme-Set „{0}“ liegt nicht auf diesem Gerät. Vor dem Start muss es importiert werden.',
              [ref.name],
            );
          } else if (facts.templates == 0) {
            warn(formatPart, 'Das Meme-Set „{0}“ enthält keine Vorlagen.', [
              ref.name,
            ]);
          } else {
            templates += facts.templates;
          }
        }
        if (complete && templates > 0 && templates < meme.rounds) {
          warn(
            formatPart,
            'Die Meme-Sets enthalten nur {0} Vorlagen für {1} Runden: Vorlagen wiederholen sich.',
            [templates, meme.rounds],
          );
        }
      }
  }

  // 3. Teams.
  for (final name in _repeated([for (final team in quiz.teams) team.name])) {
    warn(const QuizTeamsPart(), 'Der Teamname „{0}“ ist mehrfach vergeben.', [
      name,
    ]);
  }

  // 4. Questions: the rules of every kind plus those of each kind.
  final prompts = <String, int>{};
  for (final (index, question) in quiz.questions.indexed) {
    final part = QuizQuestionPart(question.id);
    for (final finding in [
      ..._timeFindings(question),
      ..._kindFindings(question, needsSolution: needsSolution),
    ]) {
      warn(part, finding.message, finding.arguments);
    }
    final prompt = normalizeAnswer(markdownToPlain(question.prompt));
    if (prompt.isEmpty) continue;
    final first = prompts.putIfAbsent(prompt, () => index);
    if (first != index) {
      warn(part, 'Der Fragetext kommt auch in Frage {0} vor.', [first + 1]);
    }
  }

  // 5. Slides: the existing category slide warning.
  if (quiz.hasPartialCategorySlides) {
    final coverage = quiz.categorySlideCoverage;
    warn(
      const QuizSlidesPart(),
      '{0} von {1} Fragen haben keine Folie zu ihrer Kategorie. Sie starten ohne Kategorie-Folie.',
      [coverage.uncovered, quiz.questions.length],
    );
  }

  // 6. Jokers that cannot do anything in this quiz.
  for (final joker in quiz.jokers) {
    final useless = switch (joker) {
      ReduceOptionsJoker() =>
        quiz.questions.any((question) => question.reducible) ? null : 'Der Joker „Antworten reduzieren“ passt zu keiner Frage dieses Quiz.',
      ExtraTimeJoker() =>
        quiz.questions.any((question) => question.hasTimeLimit) ? null : 'Der Joker „Zusatzzeit“ wirkt bei keiner Frage: Keine hat ein Zeitlimit.',
      // These work with every question.
      CreditJoker() ||
      ForcedStakeJoker() ||
      DoublePointsJoker() ||
      AudienceJoker() => null,
    };
    if (useless != null && quiz.questions.isNotEmpty) {
      warn(QuizJokersPart(joker.id), useless);
    }
  }

  // 7. Design: the existing readability warnings.
  var teamColours = 0;
  for (final warning in quiz.design.warnings) {
    switch (warning) {
      case LowAccentContrast(:final ratio):
        warn(
          const QuizDesignPart(),
          'Akzentfarbe und Hintergrund unterscheiden sich kaum (Kontrast {0}:1, empfohlen mindestens 3:1). Knöpfe sind schwer zu erkennen.',
          [ratio.toStringAsFixed(1)],
        );
      case LowTeamContrast():
        teamColours++;
      case AccentLikeTeamColor():
        // Told in the design editor; never worth a question before a game.
        break;
    }
  }
  if (teamColours > 0) {
    warn(
      const QuizDesignPart(),
      '{0} Teamfarben sind auf dem gewählten Hintergrund schwer zu erkennen.',
      [teamColours],
    );
  }

  // Errors first; each group keeps the order of the quiz.
  return QualityReport(
    List.unmodifiable([
      for (final finding in found)
        if (finding.isBlocking) finding,
      for (final finding in found)
        if (!finding.isBlocking) finding,
    ]),
  );
}

typedef _Finding = ({String message, List<Object> arguments});

_Finding _finding(String message, [List<Object> arguments = const []]) =>
    (message: message, arguments: arguments);

/// Values that occur more than once, compared like answers (case and
/// surrounding blanks do not matter); each repetition once, as first written.
List<String> _repeated(Iterable<String> values) {
  final first = <String, String>{};
  final counts = <String, int>{};
  for (final value in values) {
    final key = normalizeAnswer(value);
    if (key.isEmpty) continue;
    first.putIfAbsent(key, () => value.trim());
    counts[key] = (counts[key] ?? 0) + 1;
  }
  return [
    for (final entry in counts.entries)
      if (entry.value > 1) first[entry.key]!,
  ];
}

/// Time limits that do not fit [question] or its media.
List<_Finding> _timeFindings(Question question) {
  if (!question.hasTimeLimit || question.softTimeLimit) return const [];
  final limit = question.timeLimit;
  final minimum = minimumAnswerTime(question);
  return [
    if (limit < minimum)
      _finding(
        'Das Zeitlimit von {0} s ist für diese Frageart sehr kurz (empfohlen: mindestens {1} s).',
        [limit.inSeconds, minimum.inSeconds],
      )
    else if (limit > QualityLimits.longestTimeLimit)
      _finding(
        'Das Zeitlimit von {0} Minuten ist ungewöhnlich lang. Bitte prüfen, ob es stimmt.',
        [limit.inMinutes],
      ),
    for (final media in question.media)
      // Exhaustive: a new media kind decides whether it has a duration.
      ...switch (media) {
        AudioAttachment(:final playbackLimitSeconds?, softPlaybackLimit: false)
            when playbackLimitSeconds > limit.inSeconds =>
          [
            _finding(
              'Ein Audio darf {0} s lang laufen, die Frage endet aber schon nach {1} s.',
              [playbackLimitSeconds, limit.inSeconds],
            ),
          ],
        AudioAttachment() ||
        ImageAttachment() ||
        VideoAttachment() ||
        CodeAttachment() ||
        GeoAttachment() => const <_Finding>[],
      },
    if (question.pictureReveal?.duration case final duration?
        when duration > limit)
      _finding(
        'Das schrittweise Aufdecken dauert {0} s, die Frage endet aber schon nach {1} s: Das Bild wird nie ganz sichtbar.',
        [duration.inSeconds, limit.inSeconds],
      ),
  ];
}

/// The rules of each question kind. Exhaustive: a new kind must decide.
List<_Finding> _kindFindings(
  Question question, {
  required bool needsSolution,
}) => switch (question) {
  MultipleChoiceQuestion(
    :final options,
    :final solutionOptionIds,
    :final allowMultipleAnswers,
  ) =>
    [
      for (final label in _repeated([for (final o in options) o.label]))
        _finding('Die Antwortmöglichkeit „{0}“ kommt mehrfach vor.', [label]),
      if (needsSolution &&
          allowMultipleAnswers &&
          options.length > 1 &&
          options.every((o) => solutionOptionIds.contains(o.id)))
        _finding('Alle Antwortmöglichkeiten sind als richtig markiert.'),
    ],
  // Two fixed answers and one solution: the validation covers it all.
  TrueFalseQuestion() => const [],
  ShortAnswerQuestion(
    :final acceptedAnswers,
    :final maxEdits,
    :final manualGrading,
  ) =>
    [
      for (final answer in _repeated(acceptedAnswers ?? const []))
        _finding('Die Textlösung „{0}“ ist mehrfach eingetragen.', [answer]),
      // With as many allowed typos as the solution has characters,
      // any input of that length counts as right.
      if (!manualGrading && maxEdits > 0)
        for (final answer in acceptedAnswers ?? const <String>[])
          if (normalizeAnswer(answer).runes.length case final length
              when length > 0 && length <= maxEdits)
            _finding(
              'Die Fehlertoleranz ({0}) ist für die kurze Lösung „{1}“ zu groß: Auch falsche Eingaben gelten als richtig.',
              [maxEdits, answer.trim()],
            ),
    ],
  OrderingQuestion(:final items) => [
    for (final label in _repeated([for (final item in items) item.label]))
      _finding(
        'Das Element „{0}“ kommt mehrfach vor: Die Reihenfolge ist nicht eindeutig.',
        [label],
      ),
  ],
  // Equal right items are interchangeable (schema 13); equal left items
  // cannot be told apart.
  MatchingQuestion(:final leftItems) => [
    for (final label in _repeated([for (final item in leftItems) item.label]))
      _finding(
        'Der linke Begriff „{0}“ kommt mehrfach vor: Die Zuordnung ist nicht eindeutig.',
        [label],
      ),
  ],
  EstimationQuestion(
    :final toleranceOnly,
    :final minAccepted,
    :final maxAccepted,
  ) =>
    [
      if (toleranceOnly && minAccepted != null && minAccepted == maxAccepted)
        _finding(
          'Bei „Nur Toleranz“ sind Unter- und Obergrenze gleich: Nur der exakte Wert gibt Punkte.',
        ),
    ],
  LocationQuestion(:final fullPointsKm) => [
    if (fullPointsKm == 0)
      _finding(
        'Volle Punkte gibt es nur bei 0 km Abstand: Praktisch niemand erreicht die volle Punktzahl.',
      ),
  ],
  ImagePinQuestion(:final areas, :final falloff) => [
    if (areas != null && areas.any(_coversPicture))
      _finding(
        'Ein Zielbereich bedeckt fast das ganze Bild: Fast jede Markierung ist richtig.',
      ),
    if (areas != null &&
        areas.isNotEmpty &&
        falloff == 0 &&
        areas.every(_hardToHit))
      _finding(
        'Der Zielbereich ist sehr klein und knappe Treffer geben keine Teilpunkte: Er ist kaum zu treffen.',
      ),
  ],
  // No stored solution; only the time limit can be judged.
  CreativeQuestion() => const [],
  BuzzerQuestion(:final expectedAnswer, :final adminNotes) => [
    if (needsSolution &&
        (expectedAnswer ?? '').trim().isEmpty &&
        isBlankMarkdown(adminNotes))
      _finding(
        'Es ist keine erwartete Antwort hinterlegt: Die Spielleitung hat beim Bewerten keine Lösung vor sich.',
      ),
  ],
};

bool _coversPicture(PinArea area) {
  if (!area.isValid) return false;
  final box = (area.right - area.left) * (area.bottom - area.top);
  final share = switch (area.shape) {
    PinShape.rectangle => box,
    PinShape.ellipse => box * 0.7853981633974483,
  };
  return share >= QualityLimits.pinAreaTooLarge;
}

bool _hardToHit(PinArea area) =>
    area.isValid &&
    (area.right - area.left < QualityLimits.pinAreaTooSmall ||
        area.bottom - area.top < QualityLimits.pinAreaTooSmall);
