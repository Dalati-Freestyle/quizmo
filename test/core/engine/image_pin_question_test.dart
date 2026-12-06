/// Picture questions: mark a spot on a picture (quiz schema 22, #99).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/quiz_import_export.dart';
import 'package:quizmo/core/models/models.dart';

const kEpoch = 1700000000000000;

const picture = ImageAttachment(
  asset: MediaAsset(
    id: '6eac1db9594fa41f49be880b8dd3fa9d0a2c81361a6b2ee54896688adfb9fbbf',
    mimeType: 'image/svg+xml',
    data: 'PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxMjAgODAiPjxyZWN0IHdpZHRoPSIxMjAiIGhlaWdodD0iODAiIGZpbGw9IiMxZTg4ZTUiLz48Y2lyY2xlIGN4PSI2MCIgY3k9IjQwIiByPSIyNCIgZmlsbD0iI2ZmZWIzYiIvPjwvc3ZnPg==',
  ),
);

const question = ImagePinQuestion(
  id: 'pin',
  prompt: 'Where?',
  media: [picture],
  areas: [
    PinArea(left: 0.4, top: 0.4, right: 0.6, bottom: 0.6),
    PinArea(left: 0, top: 0, right: 0.2, bottom: 0.2, shape: PinShape.ellipse),
  ],
  falloff: 0.2,
);

ImagePinAnswer spot(double x, double y) => ImagePinAnswer(
  playerId: 'p',
  questionId: 'pin',
  clientTimestampMicros: 0,
  clockOffsetMicros: 0,
  x: x,
  y: y,
);

void main() {
  test('inside an area scores fully, outside falls off linearly', () {
    expect(question.accuracy(spot(0.5, 0.5)), 1);
    expect(question.accuracy(spot(0.1, 0.1)), 1);
    // 0.1 right of the square: half the falloff.
    expect(question.accuracy(spot(0.7, 0.5)), closeTo(0.5, 1e-9));
    expect(question.accuracy(spot(1, 1)), 0);
    // Corner of the ellipse's frame lies outside the ellipse.
    expect(question.distanceOf(spot(0, 0))! > 0, isTrue);
    expect(question.distanceOf(spot(0.2, 0.2))! > 0, isTrue);
  });

  test(
    'without falloff only hits count; spots off the picture are invalid',
    () {
      final strict = ImagePinQuestion.fromJson({
        ...question.toJson(),
        'falloff': 0,
      });
      expect(strict.accuracy(spot(0.61, 0.5)), 0);
      expect(question.accepts(spot(1.2, 0.5)), isFalse);
    },
  );

  test('the picture is not repeated in the media area', () {
    expect(question.picture, picture);
    expect(question.stageMedia, isEmpty);
    expect(question.media, [picture]);
  });

  test('guests get no target areas until the reveal', () {
    final wire = question.forWire(reveal: false);
    expect(wire, isA<ImagePinQuestion>());
    expect((wire as ImagePinQuestion).areas, isNull);
    expect(wire.hasSolution, isFalse);
    expect(wire.falloff, question.falloff);
    expect(
      (question.forWire(reveal: true) as ImagePinQuestion).areas,
      question.areas,
    );
  });

  test('validation asks for a picture and an area', () {
    expect(question.contentErrors, isEmpty);
    const empty = ImagePinQuestion(id: 'x', prompt: 'x', areas: []);
    expect(empty.structureErrors, isNotEmpty);
    expect(empty.solutionErrors, isNotEmpty);
  });

  test('grid labels for the keyboard path', () {
    expect(pinSpotLabel(0, 0), 'A1');
    expect(pinSpotLabel(0.99, 0.99), 'E5');
    expect(pinSpotLabel(1, 0.5), 'E3');
  });

  test('converting from and to other kinds lists what is lost', () {
    const choice = MultipleChoiceQuestion(
      id: 'c',
      prompt: 'c',
      options: [
        AnswerOption(id: 'a', label: 'A'),
        AnswerOption(id: 'b', label: 'B'),
      ],
      correctOptionId: 'a',
      media: [picture],
    );
    final toPin = convertQuestion(choice, question);
    expect(toPin.question, isA<ImagePinQuestion>());
    expect(toPin.todo, isNotEmpty);
    final back = convertQuestion(question, choice);
    expect(back.lost, isNotEmpty);
  });

  group('schema 22', () {
    Map<String, Object?> file(int version) => {
      'schemaVersion': version,
      'id': 'quiz',
      'name': 'Pin',
      'description': 'd',
      'category': 'c',
      'createdAtMicros': kEpoch,
      'updatedAtMicros': kEpoch,
      'questions': [question.toJson()],
      'teams': const [],
    };

    test('round-trips with the picture', () {
      final quiz = parseQuizImport(jsonEncode(file(22)));
      expect(quiz.validationErrors(), isEmpty);
      expect(quiz.questions.single, question);
    });

    test('older files cannot hold picture questions', () {
      expect(() => parseQuizImport(jsonEncode(file(21))), throwsA(anything));
    });
  });
}
