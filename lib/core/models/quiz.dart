/// The persisted definition of a reusable quiz.
library;

import 'package:equatable/equatable.dart';

import '../engine/scoring_rules.dart';
import 'jeopardy.dart';
import 'info_slide.dart';
import 'joker.dart';
import 'json.dart';
import 'picture_reveal.dart';
import 'question.dart';
import 'question_hint.dart';
import 'quiz_design.dart';
import 'quiz_format.dart';
import 'quiz_part.dart';
import 'team.dart';
import 'team_color.dart';
import 'markdown_text.dart';

/// Describes quiz content that cannot be saved or imported safely.
final class QuizValidationException implements Exception {
  /// Creates an exception containing all detected [messages].
  const QuizValidationException(this.messages);

  /// Human-readable validation failures.
  final List<String> messages;

  @override
  String toString() => 'QuizValidationException: ${messages.join(' ')}';
}

/// A named, versioned question bank that can be edited and hosted repeatedly.
///
/// Historical schema importers convert files into the current quiz model.
final class Quiz extends Equatable {
  /// Creates a quiz definition.
  const Quiz({
    required this.id,
    required this.name,
    required this.description,
    required this.category,
    required this.createdAt,
    required this.updatedAt,
    this.questions = const [],
    this.teams = const [],
    this.format = const StandardFormat(),
    this.jokers = const [],
    this.slides = const [],
    this.design = QuizDesign.none,
    this.schemaVersion = currentSchemaVersion,
  });

  /// The newest file format this version of Quizmo can read and write.
  static const int currentSchemaVersion = 32;

  /// Restores and validates a quiz definition from [json].
  factory Quiz.fromJson(JsonMap json) {
    final version = json['schemaVersion'];
    if (version is! num || !version.isFinite || version != version.toInt()) {
      throw const JsonContractException(
        'A quiz file must include an integer "schemaVersion".',
      );
    }
    if (version > currentSchemaVersion) {
      throw QuizSchemaUpdateRequiredException(
        requiredVersion: version.toInt(),
        supportedVersion: currentSchemaVersion,
      );
    }
    return switch (version.toInt()) {
      1 => Quiz._fromJsonV1(json),
      2 => Quiz._fromJsonV2(json),
      3 => Quiz._fromJsonV3(json),
      4 => Quiz._fromJsonV4(json),
      5 => Quiz._fromJsonV5(json),
      6 => Quiz._fromJsonV6(json),
      7 => Quiz._fromJsonV7(json),
      8 => Quiz._fromJsonV8(json),
      9 => Quiz._fromJsonV9(json),
      10 => Quiz._fromJsonV10(json),
      11 => Quiz._fromJsonV11(json),
      12 => Quiz._fromJsonV12(json),
      13 => Quiz._fromJsonV13(json),
      14 => Quiz._fromJsonV14(json),
      15 => Quiz._fromJsonV15(json),
      16 => Quiz._fromJsonV16(json),
      17 => Quiz._fromJsonV17(json),
      18 => Quiz._fromJsonV18(json),
      19 => Quiz._fromJsonV19(json),
      20 => Quiz._fromJsonV20(json),
      21 => Quiz._fromJsonV21(json),
      22 => Quiz._fromJsonV22(json),
      23 => Quiz._fromJsonV23(json),
      24 => Quiz._fromJsonV24(json),
      25 => Quiz._fromJsonV25(json),
      26 => Quiz._fromJsonV26(json),
      27 => Quiz._fromJsonV27(json),
      28 => Quiz._fromJsonV28(json),
      29 => Quiz._fromJsonV29(json),
      30 => Quiz._fromJsonV30(json),
      31 => Quiz._fromJsonV31(json),
      32 => Quiz._fromJsonV32(json),
      final unsupported => throw JsonContractException(
        'Unsupported quiz schemaVersion $unsupported. '
        'This app supports schema versions 1 through $currentSchemaVersion.',
      ),
    };
  }

  factory Quiz._fromJsonV1(JsonMap json) => Quiz._fromJsonV2(json);

  factory Quiz._fromJsonV2(JsonMap json) => Quiz._fromJsonV3(json);

  factory Quiz._fromJsonV3(JsonMap json) => Quiz._fromJsonV4(json);

  factory Quiz._fromJsonV4(JsonMap json) => Quiz._fromJsonV5(json);

  factory Quiz._fromJsonV5(JsonMap json) => Quiz._fromJsonV6({
    ...json,
    'questions': json.readList(
      'questions',
      (question) => {
        ...question,
        if (question['type'] == 'shortAnswer') 'manualGrading': false,
      },
    ),
  });

  factory Quiz._fromJsonV6(JsonMap json) {
    final format = json.readObjectOrNull('format');
    return Quiz._fromJsonV7({
      ...json,
      if (format?['type'] == 'standard')
        'format': {
          ...format!,
          'revealMode': SolutionRevealMode.afterEachQuestion.name,
        },
    });
  }

  /// Schema 7 and older always had a positive time limit; 0 (no limit)
  /// only exists from schema 8 on, so it stays invalid in older files.
  factory Quiz._fromJsonV7(JsonMap json) {
    for (final question in json.readList('questions', (q) => q)) {
      if (question.readInt('timeLimitMs') <= 0) {
        throw JsonContractException(
          'Question "${question['id']}" needs a positive time limit.',
        );
      }
    }
    return Quiz._fromJsonV8(json);
  }

  /// Schema 8 and older stored any ARGB team colour; schema 9 stores the name
  /// of a palette colour, so older colours move to the nearest one.
  factory Quiz._fromJsonV8(JsonMap json) => Quiz._fromJsonV9({
    ...json,
    'teams': json.readList(
      'teams',
      (team) => {
        for (final entry in team.entries)
          if (entry.key != 'colorValue') entry.key: entry.value,
        'color': TeamColor.nearest(team.readInt('colorValue')).name,
      },
    ),
  });

  /// Schema 9 has no "Biggest Snowflake" format; everything else is equal.
  factory Quiz._fromJsonV9(JsonMap json) {
    if (json.readObjectOrNull('format')?['type'] == 'snowflake') {
      throw const JsonContractException(
        'The "snowflake" format needs schemaVersion 10.',
      );
    }
    return Quiz._fromJsonV10(json);
  }

  /// Schema 10 limited each uploaded file to 20 MiB and all media of a quiz to
  /// 90 MiB; schema 11 drops both limits. Files written by older apps always
  /// respect them, so they import unchanged.
  factory Quiz._fromJsonV10(JsonMap json) => Quiz._fromJsonV11(json);

  /// Schema 11 has no stake limits in the poker format (every team could bet
  /// anything from 0 to all its chips, which the defaults keep) and no jokers.
  factory Quiz._fromJsonV11(JsonMap json) {
    final format = json.readObjectOrNull('format');
    if (format != null &&
        ((format['minStake'] ?? 0) != 0 || format['maxStake'] != null)) {
      throw const JsonContractException(
        'Poker stake limits need schemaVersion 12.',
      );
    }
    if (json['jokers'] case final List<Object?> jokers when jokers.isNotEmpty) {
      throw const JsonContractException('Jokers need schemaVersion 12.');
    }
    if (json['slides'] case final List<Object?> slides when slides.isNotEmpty) {
      throw const JsonContractException(
        'Interstitial slides need schemaVersion 12.',
      );
    }
    return Quiz._fromJsonV12(json);
  }

  /// Schema 12 has no hints; questions without hints are equal in schema 13.
  /// Right items of a matching question with the same label used to be told
  /// apart; from schema 13 on they are interchangeable, which also applies to
  /// imported older files.
  factory Quiz._fromJsonV12(JsonMap json) {
    for (final question in json.readList('questions', (q) => q)) {
      if (question['hints'] case final List<Object?> hints
          when hints.isNotEmpty) {
        throw const JsonContractException('Hints need schemaVersion 13.');
      }
    }
    return Quiz._fromJsonV13(json);
  }

  /// Schema 13 has no tolerance for estimation questions; without one they are
  /// scored exactly as before.
  factory Quiz._fromJsonV13(JsonMap json) {
    for (final question in json.readList('questions', (q) => q)) {
      if (question['minAccepted'] != null || question['maxAccepted'] != null) {
        throw const JsonContractException(
          'Estimation tolerances need schemaVersion 14.',
        );
      }
    }
    return Quiz._fromJsonV14(json);
  }

  /// Schema 14 and older store plain text: from schema 15 on prompts, host
  /// notes, hint texts and slide texts are Markdown. Characters that would
  /// format something are escaped, so older quizzes look exactly as before.
  factory Quiz._fromJsonV14(JsonMap json) => Quiz._fromJsonV15({
    ...json,
    'questions': json.readList('questions', escapeQuestionTexts),
    if (json['slides'] != null)
      'slides': json.readList('slides', escapeSlideText),
  });

  /// Schema 15 has no map questions; everything else is equal.
  factory Quiz._fromJsonV15(JsonMap json) {
    for (final question in json.readList('questions', (q) => q)) {
      if (question['type'] == 'location') {
        throw const JsonContractException(
          'Map questions need schemaVersion 16.',
        );
      }
    }
    return Quiz._fromJsonV16(json);
  }

  /// Schema 16 has no scoring mode "tolerance only" for estimation questions;
  /// everything else is equal.
  factory Quiz._fromJsonV16(JsonMap json) {
    for (final question in json.readList('questions', (q) => q)) {
      if (question['toleranceOnly'] == true) {
        throw const JsonContractException(
          'The scoring mode "tolerance only" needs schemaVersion 17.',
        );
      }
    }
    return Quiz._fromJsonV17(json);
  }

  /// Schema 17 only knows decimal estimations; everything else is equal.
  factory Quiz._fromJsonV17(JsonMap json) {
    for (final question in json.readList('questions', (q) => q)) {
      if (question['valueFormat'] != null) {
        throw const JsonContractException(
          'Time values in estimation questions need schemaVersion 18.',
        );
      }
    }
    return Quiz._fromJsonV18(json);
  }

  /// Schema 18 has no category slides; everything else is equal.
  factory Quiz._fromJsonV18(JsonMap json) {
    if (json['slides'] case final List<Object?> slides) {
      for (final slide in slides) {
        if (slide is Map && slide['category'] != null) {
          throw const JsonContractException(
            'Category slides need schemaVersion 19.',
          );
        }
      }
    }
    return Quiz._fromJsonV19(json);
  }

  /// Schema 19 only has poker jokers; everything else is equal.
  factory Quiz._fromJsonV19(JsonMap json) {
    if (json['jokers'] case final List<Object?> jokers) {
      for (final joker in jokers) {
        if (joker is Map && Joker.schema20Types.contains(joker['type'])) {
          throw const JsonContractException(
            'Jokers for standard and Jeopardy quizzes need schemaVersion 20.',
          );
        }
      }
    }
    return Quiz._fromJsonV20(json);
  }

  /// Schema 20 has no knock-out format; everything else is equal.
  factory Quiz._fromJsonV20(JsonMap json) {
    if (json.readObjectOrNull('format')?['type'] == KnockoutFormat.type) {
      throw const JsonContractException(
        'The "knockout" format needs schemaVersion 21.',
      );
    }
    return Quiz._fromJsonV21(json);
  }

  /// Schema 21 has no picture questions; everything else is equal.
  factory Quiz._fromJsonV21(JsonMap json) {
    for (final question in json.readList('questions', (q) => q)) {
      if (question['type'] == ImagePinQuestion.type) {
        throw const JsonContractException(
          'Picture questions need schemaVersion 22.',
        );
      }
    }
    return Quiz._fromJsonV22(json);
  }

  /// Schema 22 has no step by step picture reveal; everything else is equal.
  factory Quiz._fromJsonV22(JsonMap json) {
    for (final question in json.readList('questions', (q) => q)) {
      if (question['pictureReveal'] != null) {
        throw const JsonContractException(
          'Revealing a picture step by step needs schemaVersion 23.',
        );
      }
    }
    return Quiz._fromJsonV23(json);
  }

  /// Schema 23 has no creative tasks; everything else is equal.
  factory Quiz._fromJsonV23(JsonMap json) {
    for (final question in json.readList('questions', (q) => q)) {
      if (question['type'] == CreativeQuestion.type) {
        throw const JsonContractException(
          'Creative tasks need schemaVersion 24.',
        );
      }
    }
    return Quiz._fromJsonV24(json);
  }

  /// Schema 24 has no extra time and audience jokers; everything else is
  /// equal.
  factory Quiz._fromJsonV24(JsonMap json) {
    if (json['jokers'] case final List<Object?> jokers) {
      for (final joker in jokers) {
        if (joker is Map && Joker.schema25Types.contains(joker['type'])) {
          throw const JsonContractException(
            'Extra time and audience jokers need schemaVersion 25.',
          );
        }
      }
    }
    return Quiz._fromJsonV25(json);
  }

  /// Schema 25 has no design (#97); everything else is equal.
  factory Quiz._fromJsonV25(JsonMap json) {
    if (json['design'] != null) {
      throw const JsonContractException(
        'A quiz design needs schemaVersion 26.',
      );
    }
    return Quiz._fromJsonV26(json);
  }

  /// Schema 26 has no Meme-Party (#116); everything else is equal.
  factory Quiz._fromJsonV26(JsonMap json) {
    if (json.readObjectOrNull('format')?['type'] == MemeFormat.type) {
      throw const JsonContractException('Meme-Party needs schemaVersion 27.');
    }
    return Quiz._fromJsonV27(json);
  }

  factory Quiz._fromJsonV27(JsonMap json) {
    if (_containsGif(json)) {
      throw const JsonContractException('GIF media need schemaVersion 28.');
    }
    return Quiz._fromJsonV28(json);
  }

  /// Schema 28: GIF pictures (`image/gif`), used by meme templates.
  factory Quiz._fromJsonV28(JsonMap json) {
    if (json.readObjectOrNull('format')?['weights'] != null) {
      throw const JsonContractException(
        'Shares of meme sets need schemaVersion 29.',
      );
    }
    return Quiz._fromJsonV29(json);
  }

  /// Schema 29: shares of the sets of a Meme-Party (#164); without them
  /// (every older file) templates are drawn by size, as before.
  factory Quiz._fromJsonV29(JsonMap json) {
    if (_containsStart(json)) {
      throw const JsonContractException(
        'Start times of media need schemaVersion 30.',
      );
    }
    return Quiz._fromJsonV30(json);
  }

  /// Schema 30: audio and video may start at a chosen second (#172); older
  /// media start at the beginning.
  factory Quiz._fromJsonV30(JsonMap json) {
    final board = json.readObjectOrNull('format')?['board'];
    if (board is Map && board['buzzerForAll'] == true) {
      throw const JsonContractException(
        'Buzzers for everybody on a Jeopardy board need schemaVersion 31.',
      );
    }
    return Quiz._fromJsonV31(json);
  }

  /// Schema 31: a Jeopardy board may let everybody buzz in buzzer questions;
  /// on older boards the picking team answers first.
  factory Quiz._fromJsonV31(JsonMap json) {
    final format = json.readObjectOrNull('format');
    final board = format?['board'];
    if (format?['wrongPenalty'] != null ||
        (board is Map &&
            (board['wrongPenalty'] != null || board['answerers'] != null))) {
      throw const JsonContractException(
        'Adjustable penalties and "answerers" need schemaVersion 32.',
      );
    }
    if (board is! Map) return Quiz._fromJsonV32(json);
    return Quiz._fromJsonV32({
      ...json,
      'format': {
        ...format!,
        'board': <String, Object?>{
          for (final entry in board.entries)
            if (entry.key != 'buzzerForAll') '${entry.key}': entry.value,
          'answerers': board['buzzerForAll'] == true
              ? BoardAnswerers.buzzerForAll.name
              : BoardAnswerers.pickingTeam.name,
        },
      },
    });
  }

  /// Schema 32: a Jeopardy board may open every question for everybody
  /// (`answerers` replaces `buzzerForAll`), and a quiz may set what a wrong
  /// answer costs; before, the question or the row decided.
  factory Quiz._fromJsonV32(JsonMap json) {
    final quiz = Quiz.draftFromJson(json);
    quiz.validate();
    return quiz;
  }

  /// Whether any medium in [value] has a start time (since 30).
  static bool _containsStart(Object? value) => switch (value) {
    final Map<String, Object?> map =>
      map['startSeconds'] != null || map.values.any(_containsStart),
    final List<Object?> list => list.any(_containsStart),
    _ => false,
  };

  /// Whether a media asset anywhere in [value] is a GIF (allowed since 28).
  static bool _containsGif(Object? value) => switch (value) {
    final Map<String, Object?> map =>
      map['mimeType'] == 'image/gif' || map.values.any(_containsGif),
    final List<Object?> list => list.any(_containsGif),
    _ => false,
  };

  /// A quiz of the current schema without validation: an editor draft that
  /// may still be incomplete (shared editing, #93). Files go through
  /// [Quiz.fromJson].
  factory Quiz.draftFromJson(JsonMap json) {
    // Files written before formats existed have no entry: plain quiz.
    final format = switch (json.readObjectOrNull('format')) {
      final JsonMap value => QuizFormat.fromJson(value),
      null => const StandardFormat(),
    };
    final quiz = Quiz(
      schemaVersion: currentSchemaVersion,
      id: json.readString('id'),
      name: json.readString('name'),
      description: json.readString('description'),
      category: json.readString('category'),
      questions: [
        // A snowflake quiz is played without solutions; a file that still
        // carries some (e.g. converted by hand) is normalised.
        for (final question in json.readList('questions', Question.fromJson))
          format is SnowflakeFormat ? question.withoutSolution() : question,
      ],
      teams: json.readList('teams', _teamFromQuizJson),
      format: format,
      jokers: json['jokers'] == null
          ? const []
          : json.readList('jokers', Joker.fromJson),
      slides: json['slides'] == null
          ? const []
          : json.readList('slides', InfoSlide.fromJson),
      design: switch (json.readObjectOrNull('design')) {
        final JsonMap value => QuizDesign.fromJson(value),
        null => QuizDesign.none,
      },
      createdAt: DateTime.fromMicrosecondsSinceEpoch(
        json.readInt('createdAtMicros'),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMicrosecondsSinceEpoch(
        json.readInt('updatedAtMicros'),
        isUtc: true,
      ),
    );
    return quiz;
  }

  /// Current schema version of the in-memory quiz after migration.
  final int schemaVersion;

  /// Stable identifier used by the local library.
  final String id;

  /// Short title rendered in the quiz library.
  final String name;

  /// Longer summary shown before hosting the quiz.
  final String description;

  /// Top-level grouping label for the quiz library.
  final String category;

  /// Ordered question bank presented to the host.
  final List<Question> questions;

  /// Optional teams offered to joining players.
  final List<Team> teams;

  /// How the question bank is played; see [QuizFormat].
  final QuizFormat format;

  /// Jokers every team may play; empty for a quiz without jokers.
  final List<Joker> jokers;

  /// Unscored interstitial slides, each placed before a question.
  final List<InfoSlide> slides;

  /// Logo, colours and font on the TV and the player devices (#97).
  final QuizDesign design;

  /// Instant at which this quiz was first created.
  final DateTime createdAt;

  /// Instant at which this quiz was last changed.
  final DateTime updatedAt;

  /// Teams keyed by their stable IDs for the quiz engine.
  Map<String, Team> get teamsById => {for (final team in teams) team.id: team};

  /// Every category of the questions and slides, each once (the first
  /// spelling wins), in the order they appear.
  List<String> get categories {
    final seen = <String>{};
    return [
      for (final category in [
        for (final question in questions) question.category,
        for (final slide in slides) slide.category,
      ])
        if (normalizedCategory(category) case final name?)
          if (seen.add(name.toLowerCase())) name,
    ];
  }

  /// Which questions have a slide for their category (`covered`) and which
  /// do not (`uncovered`, also questions without a category), plus the
  /// categories that lack a slide.
  ({int covered, int uncovered, List<String> missing})
  get categorySlideCoverage {
    var covered = 0;
    var uncovered = 0;
    final missing = <String>[];
    for (final question in questions) {
      if (categorySlideOf(slides, question.category) != null) {
        covered++;
      } else {
        uncovered++;
        if (normalizedCategory(question.category) case final name?
            when !missing.any((m) => sameCategory(m, name))) {
          missing.add(name);
        }
      }
    }
    return (covered: covered, uncovered: uncovered, missing: missing);
  }

  /// Whether some questions have a category slide and others do not: then
  /// "category slide before every question" would only work for some.
  bool get hasPartialCategorySlides {
    final coverage = categorySlideCoverage;
    return coverage.covered > 0 && coverage.uncovered > 0;
  }

  /// Reports every content violation that prevents a safe save or import.
  List<String> validationErrors() => List.unmodifiable([
    for (final issue in validationIssues()) issue.message,
  ]);

  /// The violations of [validationErrors], in the same order, each with the
  /// part of the quiz it concerns (the quality check leads the host there).
  List<QuizIssue> validationIssues() {
    final issues = <QuizIssue>[];
    void add(QuizPart part, String message) =>
        issues.add(QuizIssue(part, message));
    void addAll(QuizPart part, Iterable<String> messages) {
      for (final message in messages) {
        add(part, message);
      }
    }

    const details = QuizDetailsPart();
    const teamsPart = QuizTeamsPart();
    const formatPart = QuizFormatPart();
    if (schemaVersion != currentSchemaVersion) {
      add(
        details,
        'Unsupported quiz schemaVersion $schemaVersion. '
        'Expected $currentSchemaVersion.',
      );
    }
    if (id.trim().isEmpty) add(details, 'Quiz ID must not be empty.');
    if (name.trim().isEmpty) add(details, 'Quiz name must not be empty.');
    if (description.trim().isEmpty) {
      add(details, 'Quiz description must not be empty.');
    }
    if (category.trim().isEmpty) {
      add(details, 'Quiz category must not be empty.');
    }
    if (updatedAt.isBefore(createdAt)) {
      add(details, 'Quiz updatedAt must not be before createdAt.');
    }
    for (final id in _duplicateIds(teams.map((team) => team.id))) {
      add(teamsPart, 'Duplicate team ID "$id".');
    }
    for (final id in _duplicateIds(questions.map((question) => question.id))) {
      add(QuizQuestionPart(id), 'Duplicate question ID "$id".');
    }

    for (final team in teams) {
      if (team.id.trim().isEmpty) {
        add(teamsPart, 'A team ID must not be empty.');
      }
      if (team.name.trim().isEmpty) {
        add(teamsPart, 'Team "${team.id}" needs a name.');
      }
    }
    for (final question in questions) {
      addAll(
        QuizQuestionPart(question.id),
        _questionValidationErrors(
          question,
          needsSolution: format is! SnowflakeFormat,
        ),
      );
    }
    switch (format) {
      case PokerFormat(:final startingChips, :final minStake, :final maxStake):
        if (startingChips < 1 || startingChips > 1000000) {
          add(formatPart, 'Startchips müssen zwischen 1 und 1000000 liegen.');
        }
        if (minStake < 0 || minStake > startingChips) {
          add(
            formatPart,
            'Der Mindesteinsatz muss zwischen 0 und den Startchips liegen.',
          );
        }
        if (maxStake != null &&
            (maxStake < 1 || maxStake < minStake || maxStake > startingChips)) {
          add(
            formatPart,
            'Der Höchsteinsatz muss zwischen dem Mindesteinsatz (mindestens 1) '
            'und den Startchips liegen.',
          );
        }
      case StandardFormat(:final wrongPenalty):
        addAll(formatPart, wrongPenalty?.validationErrors ?? const []);
      case KnockoutFormat(:final lives, :final wrongPenalty):
        addAll(formatPart, wrongPenalty?.validationErrors ?? const []);
        if (lives < 1 || lives > 99) {
          add(formatPart, 'Ein Team braucht 1 bis 99 Leben.');
        }
      case SnowflakeFormat():
        for (final question in questions) {
          if (!question.supportsUniqueness) {
            add(
              QuizQuestionPart(question.id),
              'Biggest Snowflake unterstützt die Frage "${question.id}" '
              'nicht: nur Multiple Choice, Wahr/Falsch, Reihenfolge und '
              'Zuordnung sind möglich.',
            );
          } else if (question.hasSolution) {
            add(
              QuizQuestionPart(question.id),
              'Biggest Snowflake speichert keine Lösung: Frage '
              '"${question.id}" enthält eine.',
            );
          }
        }
      case JeopardyFormat(:final board):
        addAll(formatPart, _jeopardyValidationErrors(board, questions));
      case final MemeFormat meme:
        addAll(formatPart, meme.validationErrors);
        if (questions.isNotEmpty) {
          add(formatPart, 'Eine Meme-Party hat keine Fragen.');
        }
        if (teams.isNotEmpty) {
          add(teamsPart, 'Eine Meme-Party wird ohne Teams gespielt.');
        }
        if (jokers.isNotEmpty || slides.isNotEmpty) {
          add(
            formatPart,
            'Eine Meme-Party hat keine Joker und keine Zwischenfolien.',
          );
        }
    }
    for (final joker in jokers) {
      addAll(QuizJokersPart(joker.id), joker.validationErrors(format));
    }
    if (jokers.map((joker) => joker.id).toSet().length != jokers.length) {
      add(
        const QuizJokersPart(),
        'Jeder Joker darf nur einmal pro Quiz vorkommen.',
      );
    }
    final questionIds = questions.map((question) => question.id).toSet();
    for (final slide in slides) {
      addAll(QuizSlidesPart(slide.id), slide.validationErrors(questionIds));
    }
    if (slides.map((slide) => slide.id).toSet().length != slides.length) {
      add(const QuizSlidesPart(), 'Jede Zwischenfolie braucht eine eigene ID.');
    }
    final introduced = [
      for (final slide in slides)
        if (normalizedCategory(slide.category) case final category?)
          category.toLowerCase(),
    ];
    if (introduced.toSet().length != introduced.length) {
      add(
        const QuizSlidesPart(),
        'Jede Kategorie kann nur eine Kategorie-Folie haben.',
      );
    }
    const designPart = QuizDesignPart();
    addAll(designPart, design.validationErrors);
    if (design.logo case final logo? when !logo.hasData) {
      add(designPart, 'Die Logo-Datei fehlt im Quiz.');
    }
    return List.unmodifiable(issues);
  }

  /// Throws a [QuizValidationException] when this quiz cannot be persisted.
  void validate() {
    final errors = validationErrors();
    if (errors.isNotEmpty) throw QuizValidationException(errors);
  }

  /// Returns a copy with selected fields replaced.
  Quiz copyWith({
    int? schemaVersion,
    String? id,
    String? name,
    String? description,
    String? category,
    List<Question>? questions,
    List<Team>? teams,
    QuizFormat? format,
    List<Joker>? jokers,
    List<InfoSlide>? slides,
    QuizDesign? design,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => Quiz(
    schemaVersion: schemaVersion ?? this.schemaVersion,
    id: id ?? this.id,
    name: name ?? this.name,
    description: description ?? this.description,
    category: category ?? this.category,
    questions: questions ?? this.questions,
    teams: teams ?? this.teams,
    format: format ?? this.format,
    jokers: jokers ?? this.jokers,
    slides: slides ?? this.slides,
    design: design ?? this.design,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  /// Serializes this complete quiz as one standalone document.
  JsonMap toJson() => {
    'schemaVersion': schemaVersion,
    'id': id,
    'name': name,
    'description': description,
    'category': category,
    'questions': questions
        .map((question) => question.toJson())
        .toList(growable: false),
    'teams': teams.map(_teamToQuizJson).toList(growable: false),
    'format': format.toJson(),
    'jokers': jokers.map((joker) => joker.toJson()).toList(growable: false),
    'slides': slides.map((slide) => slide.toJson()).toList(growable: false),
    if (!design.isDefault) 'design': design.toJson(),
    'createdAtMicros': createdAt.toUtc().microsecondsSinceEpoch,
    'updatedAtMicros': updatedAt.toUtc().microsecondsSinceEpoch,
  };

  @override
  List<Object?> get props => [
    schemaVersion,
    id,
    name,
    description,
    category,
    questions,
    teams,
    format,
    jokers,
    slides,
    design,
    createdAt,
    updatedAt,
  ];
}

/// Reads a team of a quiz file: its colour is a palette name (schema 9).
Team _teamFromQuizJson(JsonMap json) {
  final name = json.readString('color');
  final color = TeamColor.byName(name);
  if (color == null) {
    throw JsonContractException(
      'Unknown team colour "$name". Use one of: '
      '${TeamColor.values.map((c) => c.name).join(', ')}.',
    );
  }
  return Team.fromJson({
    for (final entry in json.entries)
      if (entry.key != 'color') entry.key: entry.value,
    'colorValue': color.argb,
  });
}

/// Writes a team of a quiz file with the name of its palette colour.
JsonMap _teamToQuizJson(Team team) => {
  for (final entry in team.toJson().entries)
    if (entry.key != 'colorValue') entry.key: entry.value,
  'color': TeamColor.nearest(team.colorValue).name,
};

/// A quiz file that requires a newer version of Quizmo.
final class QuizSchemaUpdateRequiredException extends JsonContractException {
  /// Creates an update request for an unsupported newer schema.
  QuizSchemaUpdateRequiredException({
    required this.requiredVersion,
    required this.supportedVersion,
  }) : super(
         'Unsupported quiz schemaVersion $requiredVersion. '
         'This app supports up to $supportedVersion. '
         'Update Quizmo, then import this file again.',
       );

  /// Schema version required by the file.
  final int requiredVersion;

  /// Newest schema version supported by the installed app.
  final int supportedVersion;
}

/// Every id of [ids] that was seen before, once per repetition.
List<String> _duplicateIds(Iterable<String> ids) {
  final seen = <String>{};
  return [
    for (final id in ids)
      if (!seen.add(id)) id,
  ];
}

void _addDuplicateIdError(
  List<String> errors,
  Iterable<String> ids,
  String itemLabel,
) {
  for (final id in _duplicateIds(ids)) {
    errors.add('Duplicate $itemLabel ID "$id".');
  }
}

List<String> _jeopardyValidationErrors(
  JeopardyBoard board,
  List<Question> questions,
) {
  final errors = [...board.validationErrors()];
  final known = {for (final question in questions) question.id};
  for (final id in board.questionIds) {
    if (!known.contains(id)) {
      errors.add('The Jeopardy board references unknown question "$id".');
    }
  }
  return errors;
}

List<String> _questionValidationErrors(
  Question question, {
  required bool needsSolution,
}) => [
  if (question.scoringRule is SpeedBonusRule && !question.hasTimeLimit)
    'Question "${question.id}" needs a time limit for the speed bonus.',
  if (question.media.length + question.solutionMedia.length > 10)
    'Maximal zehn Medien pro Frage.',
  if (question.pictureReveal case final reveal?)
    ...[
      ...reveal.validationErrors,
      if (question.ownPicture case final picture?)
        if (!revealablePictureTypes.contains(picture.asset.mimeType))
          'Schrittweise aufdecken geht nur mit JPEG-, PNG- oder WebP-Bildern.'
        else
          null
      else
        'Schrittweise aufdecken braucht ein Bild unter den Fragemedien.',
    ].nonNulls,
  for (final media in [...question.media, ...question.solutionMedia]) ...[
    ...media.validationErrors,
    if (media.asset != null && !media.asset!.hasData)
      'Medien-Datei fehlt im Quiz.',
  ],
  if (question.hints.length > QuestionHint.maxPerQuestion)
    'Maximal zehn Tipps pro Frage.',
  for (final hint in question.hints) ...[
    ...hint.validationErrors,
    for (final media in hint.media)
      if (media.asset != null && !media.asset!.hasData)
        'Medien-Datei fehlt im Quiz.',
  ],
  ...switch (question) {
    MultipleChoiceQuestion(
      :final id,
      :final prompt,
      :final timeLimit,
      :final options,
      :final solutionOptionIds,
      :final allowMultipleAnswers,
    ) =>
      _multipleChoiceValidationErrors(
        id: id,
        prompt: prompt,
        timeLimit: timeLimit,
        options: options,
        correctOptionIds: solutionOptionIds,
        allowMultipleAnswers: allowMultipleAnswers,
        needsSolution: needsSolution,
      ),
    ShortAnswerQuestion() ||
    OrderingQuestion() ||
    MatchingQuestion() ||
    LocationQuestion() ||
    ImagePinQuestion() ||
    CreativeQuestion() ||
    EstimationQuestion() ||
    TrueFalseQuestion() => [
      ..._baseQuestionValidationErrors(
        id: question.id,
        prompt: question.prompt,
        timeLimit: question.timeLimit,
      ),
      ...question.structureErrors,
      if (needsSolution) ...question.solutionErrors,
    ],
    BuzzerQuestion(:final id, :final prompt, :final timeLimit) => [
      ..._baseQuestionValidationErrors(
        id: id,
        prompt: prompt,
        timeLimit: timeLimit,
      ),
      ...question.contentErrors,
    ],
  },
];

List<String> _multipleChoiceValidationErrors({
  required String id,
  required String prompt,
  required Duration timeLimit,
  required List<AnswerOption> options,
  required List<String> correctOptionIds,
  required bool allowMultipleAnswers,
  required bool needsSolution,
}) {
  final errors = _baseQuestionValidationErrors(
    id: id,
    prompt: prompt,
    timeLimit: timeLimit,
  );
  if (options.length < 2) {
    errors.add('Multiple-choice question "$id" needs at least two options.');
  }
  _addDuplicateIdError(errors, options.map((option) => option.id), 'option');
  for (final option in options) {
    if (option.id.trim().isEmpty) {
      errors.add('An option ID in question "$id" must not be empty.');
    }
    if (option.label.trim().isEmpty) {
      errors.add('Option "${option.id}" in question "$id" needs a label.');
    }
  }
  if (needsSolution &&
      (correctOptionIds.isEmpty ||
          correctOptionIds.toSet().length != correctOptionIds.length ||
          (!allowMultipleAnswers && correctOptionIds.length != 1) ||
          !correctOptionIds.every(
            (id) => options.any((option) => option.id == id),
          ))) {
    errors.add(
      'Multiple-choice question "$id" needs a correctOptionId from its options.',
    );
  }
  return errors;
}

List<String> _baseQuestionValidationErrors({
  required String id,
  required String prompt,
  required Duration timeLimit,
}) {
  final errors = <String>[];
  if (id.trim().isEmpty) errors.add('A question ID must not be empty.');
  if (isBlankMarkdown(prompt)) {
    errors.add('Question "$id" needs a prompt.');
  }
  if (timeLimit < Duration.zero) {
    errors.add('Question "$id" must not have a negative time limit.');
  }
  return errors;
}

/// [question] (JSON of schema 14 or older) with its plain texts escaped for
/// Markdown.
JsonMap escapeQuestionTexts(JsonMap question) => {
  ...question,
  if (question['prompt'] case final String prompt)
    'prompt': escapeMarkdown(prompt),
  if (question['adminNotes'] case final String notes)
    'adminNotes': escapeMarkdown(notes),
  if (question['hints'] case final List<Object?> hints)
    'hints': [
      for (final hint in hints)
        if (hint is JsonMap && hint['text'] is String)
          {...hint, 'text': escapeMarkdown(hint['text']! as String)}
        else
          hint,
    ],
};

/// [slide] (JSON of schema 14 or older) with its plain text escaped.
JsonMap escapeSlideText(JsonMap slide) => {
  ...slide,
  if (slide['text'] case final String text) 'text': escapeMarkdown(text),
};
