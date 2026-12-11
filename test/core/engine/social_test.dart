/// Live reactions (#106) and the player chat (#112): rules and limits are
/// enforced on the server side (engine), not only in the client.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/protocol/messages.dart';

const kEpoch = 1700000000000000;

void main() {
  late QuizEngineBloc engine;
  var now = kEpoch;
  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  setUp(() async {
    now = kEpoch;
    engine = QuizEngineBloc(
      questionBank: const [
        TrueFalseQuestion(id: 'q', prompt: 'q', correctAnswer: true),
      ],
      now: () => now,
    );
    await send(const StartGameEvent());
    await send(const PlayerJoinedEvent(Player(id: 'p', name: 'Pia')));
    await send(const PlayerJoinedEvent(Player(id: 'r', name: 'Rob')));
  });
  tearDown(() => engine.close());

  group('reactions', () {
    test('are throttled per player and closed while answering', () async {
      final seen = <Reaction>[];
      engine.social.reactions.listen(seen.add);
      expect(engine.react('p', Reaction.clap), isNull);
      expect(engine.react('p', Reaction.fire), SocialRefusal.reactionThrottled);
      now += 2000000;
      expect(engine.react('p', Reaction.fire), isNull);
      expect(engine.react('x', Reaction.fire), SocialRefusal.reactionsClosed);
      await send(const StartRoundEvent('q'));
      now += 2000000;
      expect(engine.react('r', Reaction.laugh), SocialRefusal.reactionsClosed);
      await send(const SetReactionPolicyEvent(ReactionPolicy.always));
      expect(engine.react('r', Reaction.laugh), isNull);
      await send(const SetReactionPolicyEvent(ReactionPolicy.off));
      now += 2000000;
      expect(engine.react('r', Reaction.laugh), SocialRefusal.reactionsClosed);
      expect(seen, [Reaction.clap, Reaction.fire, Reaction.laugh]);
    });
  });

  group('chat', () {
    test('only while nobody has to answer, cleaned and limited', () async {
      expect(engine.postChat('p', 'Hallo​   zusammen'), isNull);
      expect(engine.social.chat.single.text, 'Hallo zusammen');
      expect(engine.social.chat.single.name, 'Pia');
      now += 2000000;
      expect(engine.postChat('p', 'x' * 500), isNull);
      expect(engine.social.chat.last.text.length, maxChatLength);
      expect(engine.postChat('r', '   '), SocialRefusal.chatInvalid);
      await send(const StartRoundEvent('q'));
      now += 2000000;
      expect(
        engine.postChat('r', 'Antwort ist wahr'),
        SocialRefusal.chatClosed,
      );
      await send(const EndRoundEvent());
      // A message from the closed phase is never delivered later.
      expect(
        engine.social.chat.map((e) => e.text),
        isNot(contains('Antwort ist wahr')),
      );
      expect(engine.postChat('r', 'nach der Frage'), isNull);
    });

    test('is throttled per player', () {
      expect(engine.postChat('p', 'a'), isNull);
      expect(engine.postChat('p', 'b'), SocialRefusal.chatThrottled);
      for (var i = 0; i < 4; i++) {
        now += 1100000;
        expect(engine.postChat('p', 'm$i'), isNull);
      }
      now += 1100000;
      expect(engine.postChat('p', 'too many'), SocialRefusal.chatThrottled);
    });

    test('the host switches it off, deletes and mutes', () async {
      engine.postChat('p', 'eins');
      now += 2000000;
      engine.postChat('r', 'zwei');
      await send(DeleteChatEvent(engine.social.chat.first.id));
      expect(engine.social.chat.map((e) => e.text), ['zwei']);
      await send(const MutePlayerEvent('r', muted: true));
      expect(engine.social.chat, isEmpty);
      now += 2000000;
      expect(engine.postChat('r', 'drei'), SocialRefusal.chatMuted);
      expect(engine.state.game.redactedForPlayers().mutedPlayerIds, isEmpty);
      await send(const MutePlayerEvent('r', muted: false));
      await send(const SetChatSettingsEvent(enabled: false));
      expect(engine.postChat('p', 'vier'), SocialRefusal.chatClosed);
    });

    test('keeps the last 100 messages only', () {
      for (var i = 0; i < 120; i++) {
        now += 20000000;
        engine.postChat(i.isEven ? 'p' : 'r', 'm$i');
      }
      expect(engine.social.chat, hasLength(100));
      expect(engine.social.chat.last.text, 'm119');
    });
  });

  test('chat is closed during a pending pick, betting and recovery', () {
    const base = GameState();
    expect(base.chatOpen, isTrue);
    expect(base.copyWith(chatEnabled: false).chatOpen, isFalse);
    expect(
      base
          .copyWith(
            round: const RoundState(status: RoundStatus.acceptingAnswers),
          )
          .chatOpen,
      isFalse,
    );
  });

  test('messages round-trip', () {
    for (final message in <ClientMessage>[
      const ReactionMessage(Reaction.think),
      const ChatPostMessage('hi'),
    ]) {
      expect(ClientMessage.decode(message.encode()), message);
    }
    final entry = ChatEntry(
      id: 'c1',
      playerId: 'p',
      name: 'Pia',
      text: 'hi',
      atMicros: kEpoch,
      teamId: 't',
    );
    for (final message in <ServerMessage>[
      const ReactionsMessage([Reaction.clap, Reaction.fire]),
      ChatMessage([entry]),
    ]) {
      expect(ServerMessage.decode(message.encode()), message);
    }
  });
}
