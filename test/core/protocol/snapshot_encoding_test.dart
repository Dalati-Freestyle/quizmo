/// A host encodes the shared game once per broadcast (#121): the frame must
/// be exactly what the plain encoding gives.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/protocol/messages.dart';

void main() {
  const game = GameState(
    players: {'p': Player(id: 'p', name: 'Ada')},
    questionBank: [TrueFalseQuestion(id: 'q', prompt: 'Q?')],
  );

  test('a pre-encoded game gives the same frame', () {
    for (final message in [
      const GameSnapshotMessage(game),
      const GameSnapshotMessage(
        game,
        ownSubmissionAccepted: true,
        answers: PlayerAnswers(),
      ),
    ]) {
      final shared = GameSnapshotMessage(
        message.game,
        ownSubmissionAccepted: message.ownSubmissionAccepted,
        answers: message.answers,
        encodedGame: jsonEncode(game.toJson()),
      );
      expect(jsonDecode(shared.encode()), jsonDecode(message.encode()));
      expect(ServerMessage.decode(shared.encode()), message);
    }
  });
}
