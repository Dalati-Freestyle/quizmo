/// Meme-Party wire messages (#116) round-trip and map to engine events.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/meme_action_events.dart';
import 'package:quizmo/core/engine/quiz_engine_event.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/protocol/messages.dart';

void main() {
  const actions = <MemeAction>[
    MemeRerollAction(),
    MemeSubmitAction(
      entry: MemeEntry(
        imageId: 'img',
        texts: ['oben', ''],
        extras: [
          MemeExtraText(
            box: MemeTextBox(
              left: 0.1,
              top: 0.1,
              right: 0.5,
              bottom: 0.3,
              whiteBackground: true,
            ),
            text: 'extra',
          ),
        ],
      ),
      done: false,
    ),
    MemeRateAction(votingIndex: 2, vote: MemeVote.dislike, buddy: true),
    MemeSetsAction([MemeSetRef(id: 's', versionId: 'v', name: 'classic')]),
    MemeSubmitAction(
      entry: MemeEntry(imageId: 'img'),
      done: true,
      suggestBoxes: true,
    ),
    MemeTemplateVerdictAction(imageId: 'img', verdict: MemeTemplateVerdict.bad),
    MemeTemplateVerdictAction(imageId: 'img'),
    MemeFinaleVoteAction('author'),
    MemeGuessAction(votingIndex: 2, authorId: 'author'),
    MemeGuessAction(votingIndex: 0, authorId: ''),
  ];

  test('actions round-trip through the wire', () {
    for (final action in actions) {
      final decoded = ClientMessage.decode(MemeMessage(action).encode());
      expect(decoded, MemeMessage(action));
    }
  });

  test('actions become the matching engine events', () {
    expect(memeEventOf('p', actions[0]), const RerollMemeEvent('p'));
    expect(
      memeEventOf('p', actions[2]),
      const RateMemeEvent(
        playerId: 'p',
        votingIndex: 2,
        vote: MemeVote.dislike,
        buddy: true,
      ),
    );
    expect(memeEventOf('p', actions[3]), isA<ReportMemeSetsEvent>());
    expect(
      memeEventOf('p', const MemeFinaleVoteAction('author')),
      const VoteMemeFinaleEvent(playerId: 'p', authorId: 'author'),
    );
    expect(
      memeEventOf('p', actions.last),
      const GuessMemeAuthorEvent(playerId: 'p', votingIndex: 0, authorId: ''),
    );
    expect(
      memeEventOf('p', actions[4]),
      const SubmitMemeEvent(
        playerId: 'p',
        entry: MemeEntry(imageId: 'img'),
        suggestBoxes: true,
      ),
    );
    expect(
      memeEventOf('p', actions[5]),
      const RateMemeTemplateEvent(
        playerId: 'p',
        imageId: 'img',
        verdict: MemeTemplateVerdict.bad,
      ),
    );
  });
}
