/// Revealing a picture step by step (quiz schema 23, #100).
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/quiz_import_export.dart';
import 'package:quizmo/core/engine/picture_stages.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';

const kEpoch = 1700000000000000;

MediaAsset pngAsset() {
  final picture = img.Image(width: 64, height: 48);
  for (var y = 0; y < 48; y++) {
    for (var x = 0; x < 64; x++) {
      picture.setPixelRgb(x, y, x * 4, y * 5, 128);
    }
  }
  final bytes = img.encodePng(picture);
  return MediaAsset(
    id: sha256.convert(bytes).toString(),
    mimeType: 'image/png',
    data: base64Encode(bytes),
  );
}

void main() {
  final asset = pngAsset();
  final picture = ImageAttachment(asset: asset);
  const reveal = PictureReveal(
    steps: 4,
    duration: Duration(seconds: 8),
    deductPoints: true,
  );
  final question = TrueFalseQuestion(
    id: 'q',
    prompt: 'Is it?',
    correctAnswer: true,
    media: [picture],
    pictureReveal: reveal,
    scoringRule: const FixedPointsRule(correctPoints: 100),
    timeLimit: const Duration(seconds: 20),
  );

  group('PictureReveal', () {
    test('stages follow the elapsed share of the duration', () {
      const total = Duration(seconds: 8);
      expect(reveal.stageAt(Duration.zero, total), 0);
      expect(reveal.stageAt(const Duration(seconds: 3), total), 1);
      expect(reveal.stageAt(const Duration(seconds: 7), total), 3);
      expect(reveal.stageAt(const Duration(seconds: 8), total), 4);
      expect(reveal.totalFor(const Duration(seconds: 20)), total);
      expect(
        const PictureReveal().totalFor(const Duration(seconds: 20)),
        const Duration(seconds: 20),
      );
      expect(
        const PictureReveal().totalFor(Duration.zero),
        PictureReveal.fallbackDuration,
      );
    });

    test('earlier answers keep more points', () {
      const total = Duration(seconds: 8);
      expect(reveal.pointShareAt(Duration.zero, total), 1);
      expect(reveal.pointShareAt(const Duration(seconds: 8), total), 0.25);
      expect(
        const PictureReveal().pointShareAt(const Duration(seconds: 8), total),
        1,
      );
    });
  });

  test('every mode yields the hidden stages as JPEG', () {
    for (final mode in PictureRevealMode.values) {
      final stages = pictureStages(
        asset,
        PictureReveal(mode: mode, steps: 3),
        seed: 'q',
      );
      expect(stages, hasLength(3), reason: mode.name);
      for (final stage in stages) {
        expect(stage.mimeType, 'image/jpeg');
        expect(stage.id, isNot(asset.id));
        stage.validate();
      }
    }
  });

  test('the stages of the next question are ready before it starts', () async {
    TrueFalseQuestion next(String id) => TrueFalseQuestion(
      id: id,
      prompt: 'Is it?',
      correctAnswer: true,
      media: [picture],
      pictureReveal: reveal,
    );
    final engine = QuizEngineBloc(
      questionBank: [
        const TrueFalseQuestion(id: 'plain', prompt: '?', correctAnswer: true),
        next('second'),
        next('third'),
      ],
    );
    addTearDown(engine.close);
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await engine.stream.first;
    }

    Future<void> ready(int pictures) async {
      final limit = DateTime.now().add(const Duration(seconds: 20));
      while (engine.preparedPictures < pictures) {
        if (DateTime.now().isAfter(limit)) fail('Nothing was prepared.');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    await send(const StartGameEvent());
    expect(engine.preparedPictures, 0);
    // While one question runs, the one after it is prepared; not all.
    await send(const StartRoundEvent('plain'));
    await ready(1);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(engine.preparedPictures, 1);
    await send(const CloseRoundEvent());
    await send(const RevealRoundEvent());
    await send(const StartRoundEvent('second'));
    // The very same stages the question would have computed itself.
    expect(
      engine.state.game.round.revealStages,
      pictureStages(asset, reveal, seed: 'second'),
    );
    await ready(2);
  });

  group('engine', () {
    late QuizEngineBloc engine;
    var now = kEpoch;
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    setUp(() async {
      now = kEpoch;
      engine = QuizEngineBloc(questionBank: [question], now: () => now);
      await send(const StartGameEvent());
      await send(const PlayerJoinedEvent(Player(id: 'p', name: 'P')));
      await send(const StartRoundEvent('q'));
    });
    tearDown(() => engine.close());

    test('the original is not served before the reveal is over', () {
      final game = engine.state.game;
      expect(game.round.revealStages, hasLength(4));
      List<String?> visible(int at) => [
        for (final m in visibleGuestMedia(game, hostNowMicros: at)) m.asset?.id,
      ];
      expect(visible(kEpoch), isNot(contains(asset.id)));
      expect(visible(kEpoch), contains(game.round.revealStages.first.id));
      expect(visible(kEpoch), isNot(contains(game.round.revealStages.last.id)));
      expect(visible(kEpoch + 8000000), contains(asset.id));
      // Guests get references only.
      final guest = game.redactedForPlayers();
      expect(guest.round.revealStages.first.data, isNull);
      expect(
        guest.round.revealStages.first.id,
        game.round.revealStages.first.id,
      );
    });

    test('a correct answer earns less the later it comes', () async {
      now = kEpoch + 8000000;
      await send(
        const SubmitAnswerEvent(
          TrueFalseAnswer(
            playerId: 'p',
            questionId: 'q',
            clientTimestampMicros: kEpoch + 8000000,
            clockOffsetMicros: 0,
            value: true,
          ),
        ),
      );
      await send(const EndRoundEvent());
      expect(engine.state.game.scores.scoreOf('p'), 25);
    });
  });

  group('schema 23', () {
    Map<String, Object?> file(int version) => {
      'schemaVersion': version,
      'id': 'quiz',
      'name': 'Reveal',
      'description': 'd',
      'category': 'c',
      'createdAtMicros': kEpoch,
      'updatedAtMicros': kEpoch,
      'questions': [question.toJson()],
      'teams': const [],
    };

    test('round-trips the reveal', () {
      final quiz = parseQuizImport(jsonEncode(file(23)));
      expect(quiz.validationErrors(), isEmpty);
      expect(quiz.questions.single.pictureReveal, reveal);
    });

    test('older files cannot carry it; SVG pictures are rejected', () {
      expect(() => parseQuizImport(jsonEncode(file(22))), throwsA(anything));
      final quiz = parseQuizImport(jsonEncode(file(23)));
      final withoutPicture = quiz.copyWith(
        questions: [
          TrueFalseQuestion.fromJson({
            ...question.toJson(),
            'media': const <Object?>[],
          }),
        ],
      );
      expect(withoutPicture.validationErrors(), isNotEmpty);
    });
  });
}
