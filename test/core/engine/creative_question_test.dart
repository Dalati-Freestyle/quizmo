/// Creative tasks: pictures, gallery, vote and grading (quiz schema 24, #101).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/core/data/quiz_import_export.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';

const kEpoch = 1700000000000000;

const voteTask = CreativeQuestion(
  id: 'draw',
  prompt: 'Draw!',
  judging: CreativeJudging.vote,
  timeLimit: Duration.zero,
  scoringRule: FixedPointsRule(correctPoints: 10),
);

Uint8List png() => img.encodePng(img.Image(width: 8, height: 8));

void main() {
  test(
    'a vote decides: most votes score fully, nobody votes for themselves',
    () async {
      final engine = QuizEngineBloc(
        questionBank: const [voteTask],
        now: () => kEpoch,
      );
      addTearDown(engine.close);
      Future<void> send(QuizEngineEvent event) async {
        engine.add(event);
        await pumpEventQueue();
      }

      await send(const StartGameEvent());
      for (final id in ['a', 'b', 'c']) {
        await send(PlayerJoinedEvent(Player(id: id, name: id)));
      }
      await send(const StartRoundEvent('draw'));
      // A picture must be uploaded by its author in this round first.
      final asset = engine.storeCreativeUpload('a', png(), 'image/png')!;
      expect(asset.id, sha256.convert(png()).toString());
      await send(
        SubmitAnswerEvent(
          CreativeAnswer(
            playerId: 'b',
            questionId: 'draw',
            clientTimestampMicros: kEpoch,
            clockOffsetMicros: 0,
            assetId: asset.id,
          ),
        ),
      );
      expect(engine.state.game.round.answers, isEmpty);
      for (final (id, answer) in [
        (
          'a',
          CreativeAnswer(
            playerId: 'a',
            questionId: 'draw',
            clientTimestampMicros: kEpoch,
            clockOffsetMicros: 0,
            assetId: asset.id,
          ),
        ),
        (
          'b',
          const CreativeAnswer(
            playerId: 'b',
            questionId: 'draw',
            clientTimestampMicros: kEpoch,
            clockOffsetMicros: 0,
            text: 'Einhorn',
          ),
        ),
        (
          'c',
          const CreativeAnswer(
            playerId: 'c',
            questionId: 'draw',
            clientTimestampMicros: kEpoch,
            clockOffsetMicros: 0,
            text: 'Pferd',
          ),
        ),
      ]) {
        expect(id, answer.playerId);
        await send(SubmitAnswerEvent(answer));
      }
      await send(const EndRoundEvent());
      final game = engine.state.game;
      expect(
        (
          game.round.status,
          game.round.gallery.length,
          game.round.answers.length,
        ),
        (RoundStatus.locked, 3, 3),
      );
      expect(game.round.voting, isTrue);
      expect(game.round.gallery, hasLength(3));
      // Guests see the gallery without authors and without votes.
      final guest = game.redactedForPlayers();
      expect(guest.round.gallery.every((e) => e.playerId == null), isTrue);
      // The picture can be fetched now.
      expect(
        visibleGuestMedia(game).map((m) => m.asset?.id),
        contains(asset.id),
      );
      String entryOf(String player) =>
          game.round.gallery.firstWhere((e) => e.playerId == player).id;
      await send(CastVoteEvent(playerId: 'a', entryId: entryOf('a')));
      expect(engine.state.game.round.votes, isEmpty);
      await send(CastVoteEvent(playerId: 'a', entryId: entryOf('b')));
      await send(CastVoteEvent(playerId: 'c', entryId: entryOf('b')));
      await send(CastVoteEvent(playerId: 'b', entryId: entryOf('a')));
      expect(engine.state.game.redactedForPlayers().round.votes, isEmpty);
      await send(const RevealRoundEvent());
      final scores = engine.state.game.scores;
      expect(scores.scoreOf('b'), 10);
      expect(scores.scoreOf('a'), 5);
      expect(scores.scoreOf('c'), 0);
      expect(
        engine.state.game.redactedForPlayers().round.gallery.first.playerId,
        isNotNull,
      );
    },
  );

  test('host judged tasks go to the grading flow', () {
    const task = CreativeQuestion(id: 't', prompt: 'p');
    expect(task.requiresManualGrading, isTrue);
    expect(task.resolvesItself, isFalse);
    expect(task.supportsUniqueness, isFalse);
  });

  test('pictures travel in pieces over the real server', () async {
    final engine = QuizEngineBloc(questionBank: const [voteTask]);
    final server = EmbeddedServer(engine: engine);
    final endpoint = await server.start(port: 0);
    final client = QuizClient(baseUri: endpoint.loopbackUri);
    try {
      engine.add(const StartGameEvent());
      await client.connect(name: 'Ada', handshakeProbes: 1);
      final started = client.games.firstWhere(
        (g) => g.round.question?.id == 'draw',
      );
      engine.add(const StartRoundEvent('draw'));
      await started;
      // About 150 KB: several pieces.
      final picture = img.Image(width: 300, height: 300);
      for (var y = 0; y < 300; y++) {
        for (var x = 0; x < 300; x++) {
          picture.setPixelRgb(x, y, (x * y) % 255, x % 255, y % 255);
        }
      }
      final bytes = img.encodePng(picture, level: 0);
      expect(base64Encode(bytes).length, greaterThan(48000));
      final id = await client.uploadPicture(bytes, 'image/png');
      expect(id, sha256.convert(bytes).toString());
      expect(engine.creativeUploads[id!]?.bytes, bytes);
      expect(await client.uploadPicture(Uint8List(10), 'image/gif'), isNull);
    } finally {
      await client.dispose();
      await server.stop();
      await engine.close();
    }
  });

  test('schema 24 round-trips, older files cannot hold it', () {
    Map<String, Object?> file(int version) => {
      'schemaVersion': version,
      'id': 'quiz',
      'name': 'Creative',
      'description': 'd',
      'category': 'c',
      'createdAtMicros': kEpoch,
      'updatedAtMicros': kEpoch,
      'questions': [voteTask.toJson()],
      'teams': const [],
    };
    final quiz = parseQuizImport(jsonEncode(file(24)));
    expect(quiz.questions.single, voteTask);
    expect(quiz.validationErrors(), isEmpty);
    expect(() => parseQuizImport(jsonEncode(file(23))), throwsA(anything));
  });
}
