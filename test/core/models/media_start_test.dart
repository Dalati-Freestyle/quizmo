/// Start times of audio and video (#172, quiz schema 30).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/media_timeline.dart';

void main() {
  const youtube = VideoAttachment(youtubeId: 'aqz-KE-bpKQ', startSeconds: 45);
  final audio = AudioAttachment(
    asset: MediaAsset(id: 'a' * 64, mimeType: 'audio/mpeg'),
    playbackLimitSeconds: 20,
    startSeconds: 83,
  );

  test('kept in JSON and on the wire, left out at 0', () {
    for (final media in [youtube, audio]) {
      final json =
          jsonDecode(jsonEncode(media.toJson())) as Map<String, dynamic>;
      expect(MediaAttachment.fromJson(json), media);
      expect(media.forWire()['startSeconds'], media.startSeconds);
      expect(media.withHiddenDetails(true).startSeconds, media.startSeconds);
      expect(media.withStart(0).toJson().containsKey('startSeconds'), isFalse);
      expect(media.withStart(-1).validationErrors, isNotEmpty);
      expect(media.withStart(90000).validationErrors, isNotEmpty);
    }
    const code = CodeAttachment(code: 'x');
    expect(code.withStart(5), code);
  });

  test('a quiz keeps it on both sides; schema 29 has none', () {
    final quiz = Quiz(
      id: 'q',
      name: 'n',
      description: 'd',
      category: 'c',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      questions: const [
        TrueFalseQuestion(
          id: 'f',
          prompt: 'p',
          category: 'c',
          timeLimit: Duration(seconds: 30),
          correctAnswer: true,
          media: [youtube],
          solutionMedia: [VideoAttachment(youtubeId: 'aqz-KE-bpKQ')],
        ),
      ],
    );
    Map<String, dynamic> file(Quiz quiz) =>
        jsonDecode(jsonEncode(quiz.toJson())) as Map<String, dynamic>;
    final read = Quiz.fromJson(file(quiz));
    expect(read.questions.single.media.single.startSeconds, 45);
    expect(read.questions.single.solutionMedia.single.startSeconds, 0);
    expect(
      () => Quiz.fromJson({...file(quiz), 'schemaVersion': 29}),
      throwsA(isA<JsonContractException>()),
    );
  });

  test('typed times', () {
    expect(parseMediaTime('83'), 83);
    expect(parseMediaTime(' 1:23 '), 83);
    expect(parseMediaTime('1:02:03'), 3723);
    for (final bad in ['', 'x', '1:', '1:75', '-5', '1:2:3:4', '1,5']) {
      expect(parseMediaTime(bad), isNull, reason: bad);
    }
  });
}
