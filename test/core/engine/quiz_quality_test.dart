/// Rules of the quiz quality check (#5).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/sample_quiz.dart';
import 'package:quizmo/core/engine/quiz_quality.dart';
import 'package:quizmo/core/models/models.dart';

Quiz quizOf(
  List<Question> questions, {
  QuizFormat format = const StandardFormat(),
  List<Team> teams = const [],
  List<Joker> jokers = const [],
  List<InfoSlide> slides = const [],
  QuizDesign design = QuizDesign.none,
}) => Quiz(
  id: 'quiz',
  name: 'Quiz',
  description: 'Description',
  category: 'Category',
  format: format,
  questions: questions,
  teams: teams,
  jokers: jokers,
  slides: slides,
  design: design,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

MediaAsset pngAsset() => MediaAsset.upload(
  Uint8List.fromList(const [137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3]),
  'png',
);

MediaAsset wavAsset() => MediaAsset.upload(
  Uint8List.fromList([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WAVE'.codeUnits]),
  'wav',
);

const validChoice = MultipleChoiceQuestion(
  id: 'choice',
  prompt: 'Capital of France?',
  options: [
    AnswerOption(id: 'a', label: 'Paris'),
    AnswerOption(id: 'b', label: 'Lyon'),
    AnswerOption(id: 'c', label: 'Nice'),
  ],
  correctOptionId: 'a',
);

const validTrueFalse = TrueFalseQuestion(
  id: 'tf',
  prompt: 'The earth is round.',
  correctAnswer: true,
);

/// The messages of the warnings about the question [id].
List<String> warningsOf(QualityReport report, [String? id]) => [
  for (final finding in report.warnings)
    if (id == null || finding.part == QuizQuestionPart(id)) finding.message,
];

Matcher mentions(String text) => contains(contains(text));

void main() {
  group('valid quizzes', () {
    test('a complete quiz of every kind has no findings', () {
      final report = checkQuizQuality(
        quizOf(const [
          validChoice,
          validTrueFalse,
          BuzzerQuestion(
            id: 'buzzer',
            prompt: 'Who wrote Faust?',
            expectedAnswer: 'Goethe',
          ),
          ShortAnswerQuestion(
            id: 'short',
            prompt: 'Largest planet?',
            acceptedAnswers: ['Jupiter'],
          ),
          OrderingQuestion(
            id: 'order',
            prompt: 'Sort by size.',
            items: [
              AnswerOption(id: '1', label: 'Mouse'),
              AnswerOption(id: '2', label: 'Dog'),
            ],
            correctOrder: ['1', '2'],
          ),
          MatchingQuestion(
            id: 'match',
            prompt: 'Match country and capital.',
            leftItems: [
              AnswerOption(id: 'l1', label: 'Italy'),
              AnswerOption(id: 'l2', label: 'Spain'),
            ],
            rightItems: [
              AnswerOption(id: 'r1', label: 'Rome'),
              AnswerOption(id: 'r2', label: 'Madrid'),
            ],
            correctPairs: {'l1': 'r1', 'l2': 'r2'},
          ),
          EstimationQuestion(
            id: 'estimate',
            prompt: 'Height of the Eiffel tower?',
            correctValue: 330,
          ),
          LocationQuestion(
            id: 'place',
            prompt: 'Where is Rome?',
            target: GeoPoint(41.9, 12.5),
          ),
          CreativeQuestion(
            id: 'creative',
            prompt: 'Draw a cat.',
            timeLimit: Duration(minutes: 2),
          ),
        ]),
      );
      expect(report.findings, isEmpty);
      expect(report.isClean, isTrue);
      expect(report.canStart, isTrue);
    });

    test('the example quizzes are clean', () {
      for (final quiz in createSampleQuizzes(DateTime.utc(2026))) {
        expect(checkQuizQuality(quiz).findings, isEmpty, reason: quiz.name);
      }
    });

    test('every fixture of an older release can still be started', () {
      final fixtures = Directory('test/fixtures')
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.quizmo.json'))
          .toList();
      expect(fixtures, isNotEmpty);
      for (final file in fixtures) {
        final quiz = Quiz.fromJson(
          jsonDecode(file.readAsStringSync()) as JsonMap,
        );
        final report = checkQuizQuality(quiz);
        expect(report.errors, isEmpty, reason: file.path);
        expect(report.canStart, isTrue, reason: file.path);
      }
    });

    test('the check does not change the quiz', () {
      final quiz = quizOf(const [validChoice, validTrueFalse]);
      final before = jsonEncode(quiz.toJson());
      checkQuizQuality(quiz);
      expect(jsonEncode(quiz.toJson()), before);
    });
  });

  group('blocking errors', () {
    test('are exactly the messages of the model validation', () {
      final quiz = quizOf(
        const [
          MultipleChoiceQuestion(
            id: 'no-solution',
            prompt: 'Pick one.',
            options: [
              AnswerOption(id: 'a', label: 'A'),
              AnswerOption(id: 'b', label: 'B'),
            ],
          ),
          ShortAnswerQuestion(id: 'no-answer', prompt: 'Say something.'),
          TrueFalseQuestion(id: 'no-prompt', prompt: '', correctAnswer: true),
        ],
        teams: const [Team(id: 'team', name: '')],
        format: const KnockoutFormat(lives: 0),
      ).copyWith(name: ' ');
      final report = checkQuizQuality(quiz);
      expect(report.canStart, isFalse);
      expect([
        for (final finding in report.errors) finding.message,
      ], quiz.validationErrors());
      expect(quiz.validationErrors(), hasLength(6));

      QuizPart partOf(String text) => report.errors
          .singleWhere((finding) => finding.message.contains(text))
          .part;
      expect(partOf('Quiz name'), const QuizDetailsPart());
      expect(partOf('needs a name'), const QuizTeamsPart());
      expect(partOf('correctOptionId'), const QuizQuestionPart('no-solution'));
      expect(partOf('Textlösung'), const QuizQuestionPart('no-answer'));
      expect(partOf('needs a prompt'), const QuizQuestionPart('no-prompt'));
      expect(partOf('Leben'), const QuizFormatPart());
    });

    test('come before the warnings', () {
      final report = checkQuizQuality(
        quizOf(const [
          MultipleChoiceQuestion(
            id: 'twice',
            prompt: 'Pick one.',
            options: [
              AnswerOption(id: 'a', label: 'Same'),
              AnswerOption(id: 'b', label: 'same '),
            ],
            correctOptionId: 'a',
          ),
          TrueFalseQuestion(id: 'open', prompt: 'True?'),
        ]),
      );
      expect(report.findings.map((finding) => finding.severity), [
        QualitySeverity.error,
        QualitySeverity.warning,
      ]);
      expect(report.findings.first.part, const QuizQuestionPart('open'));
    });

    test('media without their file block the start', () {
      final report = checkQuizQuality(
        quizOf([
          TrueFalseQuestion(
            id: 'picture',
            prompt: 'True?',
            correctAnswer: true,
            media: [
              ImageAttachment(
                asset: MediaAsset(id: 'a' * 64, mimeType: 'image/png'),
              ),
            ],
          ),
        ]),
      );
      expect(report.errors.single.message, 'Medien-Datei fehlt im Quiz.');
      expect(report.errors.single.part, const QuizQuestionPart('picture'));
    });

    test('a quiz without questions cannot start', () {
      for (final format in const <QuizFormat>[
        StandardFormat(),
        PokerFormat(),
        SnowflakeFormat(),
        KnockoutFormat(),
      ]) {
        final report = checkQuizQuality(quizOf(const [], format: format));
        expect(report.canStart, isFalse, reason: format.label);
        expect(report.errors.single.part, const QuizQuestionsPart());
      }
    });

    test('a Jeopardy board without any question cannot start', () {
      const board = JeopardyBoard(
        categories: [JeopardyCategory(name: 'History')],
        rowPoints: [100],
      );
      final report = checkQuizQuality(
        quizOf(const [validChoice], format: const JeopardyFormat(board)),
      );
      expect(report.errors.single.part, const QuizFormatPart());
      expect(
        report.errors.single.message,
        'Auf dem Jeopardy-Brett liegt keine Frage.',
      );
    });

    test('a Meme-Party needs no questions, only its sets', () {
      const set = MemeSetRef(id: 'set', versionId: 'v1', name: 'Classics');
      final party = quizOf(const [], format: const MemeFormat(sets: [set]));
      expect(checkQuizQuality(party).findings, isEmpty);
      final withoutSets = quizOf(const [], format: const MemeFormat());
      final report = checkQuizQuality(withoutSets);
      expect(report.canStart, isFalse);
      expect(report.errors.single.part, const QuizFormatPart());
    });
  });

  group('warnings per question kind', () {
    QualityReport check(Question question, {QuizFormat? format}) =>
        checkQuizQuality(
          quizOf([question], format: format ?? const StandardFormat()),
        );

    test('multiple choice: duplicate options and all options correct', () {
      final report = check(
        const MultipleChoiceQuestion(
          id: 'q',
          prompt: 'Pick.',
          options: [
            AnswerOption(id: 'a', label: 'Berlin'),
            AnswerOption(id: 'b', label: ' berlin'),
            AnswerOption(id: 'c', label: 'Bonn'),
          ],
          correctOptionIds: ['a', 'b', 'c'],
          allowMultipleAnswers: true,
        ),
      );
      expect(report.canStart, isTrue);
      expect(warningsOf(report, 'q'), [
        'Die Antwortmöglichkeit „{0}“ kommt mehrfach vor.',
        'Alle Antwortmöglichkeiten sind als richtig markiert.',
      ]);
      expect(report.warnings.first.arguments, ['Berlin']);
    });

    test('short answer: duplicate solutions and a too generous tolerance', () {
      final report = check(
        const ShortAnswerQuestion(
          id: 'q',
          prompt: 'How many?',
          acceptedAnswers: ['7', 'Seven', 'seven'],
          maxEdits: 1,
        ),
      );
      expect(
        warningsOf(report, 'q'),
        allOf(mentions('mehrfach eingetragen'), mentions('Fehlertoleranz')),
      );
      // The host judges: the tolerance decides nothing.
      expect(
        check(
          const ShortAnswerQuestion(
            id: 'q',
            prompt: 'How many?',
            acceptedAnswers: ['7'],
            manualGrading: true,
          ),
        ).findings,
        isEmpty,
      );
    });

    test('ordering and matching: items that cannot be told apart', () {
      expect(
        warningsOf(
          check(
            const OrderingQuestion(
              id: 'q',
              prompt: 'Sort.',
              items: [
                AnswerOption(id: '1', label: 'One'),
                AnswerOption(id: '2', label: 'one'),
              ],
              correctOrder: ['1', '2'],
            ),
          ),
        ),
        mentions('Reihenfolge ist nicht eindeutig'),
      );
      const pairs = {'l1': 'r1', 'l2': 'r2'};
      expect(
        warningsOf(
          check(
            const MatchingQuestion(
              id: 'q',
              prompt: 'Match.',
              leftItems: [
                AnswerOption(id: 'l1', label: 'Dish'),
                AnswerOption(id: 'l2', label: 'Dish'),
              ],
              rightItems: [
                AnswerOption(id: 'r1', label: 'Pork'),
                AnswerOption(id: 'r2', label: 'Beef'),
              ],
              correctPairs: pairs,
            ),
          ),
        ),
        mentions('Zuordnung ist nicht eindeutig'),
      );
      // Equal right items are interchangeable and therefore fine.
      expect(
        check(
          const MatchingQuestion(
            id: 'q',
            prompt: 'Match.',
            leftItems: [
              AnswerOption(id: 'l1', label: 'Schnitzel'),
              AnswerOption(id: 'l2', label: 'Bacon'),
            ],
            rightItems: [
              AnswerOption(id: 'r1', label: 'Pork'),
              AnswerOption(id: 'r2', label: 'Pork'),
            ],
            correctPairs: pairs,
          ),
        ).findings,
        isEmpty,
      );
    });

    test('estimation, map and picture questions: unreachable scores', () {
      expect(
        warningsOf(
          check(
            const EstimationQuestion(
              id: 'q',
              prompt: 'How high?',
              correctValue: 10,
              minAccepted: 10,
              maxAccepted: 10,
              toleranceOnly: true,
            ),
          ),
        ),
        mentions('Nur der exakte Wert'),
      );
      expect(
        warningsOf(
          check(
            const LocationQuestion(
              id: 'q',
              prompt: 'Where?',
              target: GeoPoint(1, 1),
              fullPointsKm: 0,
            ),
          ),
        ),
        mentions('0 km Abstand'),
      );
      ImagePinQuestion pin(PinArea area) => ImagePinQuestion(
        id: 'q',
        prompt: 'Mark it.',
        media: [ImageAttachment(asset: pngAsset())],
        areas: [area],
      );
      expect(
        warningsOf(
          check(pin(const PinArea(left: 0, top: 0, right: 1, bottom: 0.95))),
        ),
        mentions('fast das ganze Bild'),
      );
      expect(
        warningsOf(
          check(
            pin(const PinArea(left: 0.5, top: 0.5, right: 0.51, bottom: 0.7)),
          ),
        ),
        mentions('kaum zu treffen'),
      );
      expect(
        check(pin(const PinArea(left: 0.2, top: 0.2, right: 0.5, bottom: 0.5)))
            .findings,
        isEmpty,
      );
    });

    test('buzzer: no expected answer for the host', () {
      expect(
        warningsOf(check(const BuzzerQuestion(id: 'q', prompt: 'Who?'))),
        mentions('keine erwartete Antwort'),
      );
      expect(
        check(
          const BuzzerQuestion(
            id: 'q',
            prompt: 'Who?',
            adminNotes: 'Accept any composer.',
          ),
        ).findings,
        isEmpty,
      );
    });

    test('time limits that do not fit the kind', () {
      expect(
        warningsOf(
          check(
            const CreativeQuestion(
              id: 'q',
              prompt: 'Draw.',
              timeLimit: Duration(seconds: 20),
            ),
          ),
        ),
        mentions('sehr kurz'),
      );
      final short = check(
        const TrueFalseQuestion(
          id: 'q',
          prompt: 'True?',
          correctAnswer: true,
          timeLimit: Duration(seconds: 2),
        ),
      );
      expect(short.warnings.single.arguments, [2, 5]);
      expect(
        warningsOf(
          check(
            const TrueFalseQuestion(
              id: 'q',
              prompt: 'True?',
              correctAnswer: true,
              timeLimit: Duration(hours: 8),
            ),
          ),
        ),
        mentions('ungewöhnlich lang'),
      );
      // A soft limit and no limit at all never close the answers.
      for (final question in const [
        TrueFalseQuestion(
          id: 'q',
          prompt: 'True?',
          correctAnswer: true,
          timeLimit: Duration(seconds: 2),
          softTimeLimit: true,
        ),
        TrueFalseQuestion(
          id: 'q',
          prompt: 'True?',
          correctAnswer: true,
          timeLimit: Duration.zero,
        ),
      ]) {
        expect(check(question).findings, isEmpty);
      }
    });

    test('every kind states a minimum answer time', () {
      expect(minimumAnswerTime(validChoice), const Duration(seconds: 5));
      expect(
        minimumAnswerTime(
          OrderingQuestion(
            id: 'q',
            prompt: 'Sort.',
            items: [
              for (var i = 0; i < 9; i++)
                AnswerOption(id: '$i', label: 'Item $i'),
            ],
          ),
        ),
        const Duration(seconds: 18),
      );
    });

    test('a reveal or an audio clip longer than the time limit', () {
      final report = check(
        TrueFalseQuestion(
          id: 'q',
          prompt: 'True?',
          correctAnswer: true,
          timeLimit: const Duration(seconds: 10),
          media: [
            ImageAttachment(asset: pngAsset()),
            AudioAttachment(asset: wavAsset(), playbackLimitSeconds: 30),
          ],
          pictureReveal: const PictureReveal(duration: Duration(seconds: 40)),
        ),
      );
      expect(report.errors, isEmpty);
      expect(
        warningsOf(report, 'q'),
        allOf(mentions('Ein Audio darf'), mentions('nie ganz sichtbar')),
      );
    });

    test('the same question text twice', () {
      final report = checkQuizQuality(
        quizOf(const [
          validTrueFalse,
          validChoice,
          TrueFalseQuestion(
            id: 'again',
            prompt: ' the earth is ROUND. ',
            correctAnswer: false,
          ),
        ]),
      );
      expect(report.warnings.single.part, const QuizQuestionPart('again'));
      expect(report.warnings.single.arguments, [1]);
    });
  });

  group('warnings per format', () {
    test('Jeopardy: a question that is not on the board', () {
      const board = JeopardyBoard(
        categories: [
          JeopardyCategory(
            name: 'History',
            cells: [JeopardyCell(questionId: 'choice')],
          ),
        ],
        rowPoints: [100],
      );
      final report = checkQuizQuality(
        quizOf(const [
          validChoice,
          validTrueFalse,
        ], format: const JeopardyFormat(board)),
      );
      expect(report.errors, isEmpty);
      expect(report.warnings.single.part, const QuizQuestionPart('tf'));
    });

    test('Pokerchips: a minimum stake that forces everybody all-in', () {
      final report = checkQuizQuality(
        quizOf(const [
          validChoice,
        ], format: const PokerFormat(startingChips: 50, minStake: 50)),
      );
      expect(report.warnings.single.part, const QuizFormatPart());
      expect(
        checkQuizQuality(
          quizOf(const [validChoice], format: const PokerFormat(minStake: 10)),
        ).findings,
        isEmpty,
      );
    });

    test('Knock-out: more lives than questions', () {
      final report = checkQuizQuality(
        quizOf(const [validChoice], format: const KnockoutFormat(lives: 3)),
      );
      expect(report.warnings.single.arguments, [3, 1]);
      expect(report.warnings.single.part, const QuizFormatPart());
    });

    test('Biggest Snowflake: solution rules do not apply', () {
      final report = checkQuizQuality(
        quizOf([
          validChoice.withoutSolution(),
          validTrueFalse.withoutSolution(),
        ], format: const SnowflakeFormat()),
      );
      expect(report.findings, isEmpty);
    });

    test('Meme-Party: times and sets', () {
      const format = MemeFormat(
        sets: [
          MemeSetRef(id: 'here', versionId: 'v1', name: 'Here'),
          MemeSetRef(id: 'gone', versionId: 'v1', name: 'Gone'),
          MemeSetRef(id: 'empty', versionId: 'v1', name: 'Empty'),
        ],
        rounds: 5,
        writeSeconds: 10,
        voteSeconds: 2,
      );
      final party = quizOf(const [], format: format);
      // Without knowledge of the device only the times are judged.
      expect(warningsOf(checkQuizQuality(party)), hasLength(2));
      final report = checkQuizQuality(
        party,
        memeSets: const [
          MemeSetFacts(id: 'here', templates: 3),
          MemeSetFacts(id: 'empty', templates: 0),
        ],
      );
      expect(report.canStart, isTrue);
      expect(
        warningsOf(report),
        allOf(
          mentions('zum Beschriften'),
          mentions('pro Bewertung'),
          mentions('liegt nicht auf diesem Gerät'),
          mentions('enthält keine Vorlagen'),
        ),
      );
      final few = checkQuizQuality(
        quizOf(
          const [],
          format: const MemeFormat(
            sets: [MemeSetRef(id: 'here', versionId: 'v1', name: 'Here')],
            rounds: 5,
          ),
        ),
        memeSets: const [MemeSetFacts(id: 'here', templates: 3)],
      );
      expect(few.warnings.single.arguments, [3, 5]);
    });
  });

  group('settings', () {
    test('team names, useless jokers and category slides', () {
      final report = checkQuizQuality(
        quizOf(
          const [
            TrueFalseQuestion(
              id: 'a',
              prompt: 'One?',
              correctAnswer: true,
              category: 'History',
              timeLimit: Duration.zero,
            ),
            TrueFalseQuestion(
              id: 'b',
              prompt: 'Two?',
              correctAnswer: true,
              category: 'Music',
              timeLimit: Duration.zero,
            ),
          ],
          teams: const [
            Team(id: 't1', name: 'Red'),
            Team(id: 't2', name: 'red'),
          ],
          jokers: const [ReduceOptionsJoker(), ExtraTimeJoker(seconds: 10)],
          slides: const [
            InfoSlide(id: 'slide', title: 'History', category: 'History'),
          ],
        ),
      );
      expect(report.errors, isEmpty);
      expect(
        report.warnings.map((finding) => finding.part),
        containsAll(const <QuizPart>[
          QuizTeamsPart(),
          QuizSlidesPart(),
          QuizJokersPart('reduceOptions'),
          QuizJokersPart('extraTime'),
        ]),
      );
    });

    test('the readability warnings of the design', () {
      final report = checkQuizQuality(
        quizOf(
          const [validChoice],
          design: const QuizDesign(
            accentColor: 0x202020,
            backgroundColor: 0x222222,
          ),
        ),
      );
      expect(report.canStart, isTrue);
      expect(report.warnings, isNotEmpty);
      expect(
        report.warnings.every((f) => f.part == const QuizDesignPart()),
        isTrue,
      );
    });
  });
}
