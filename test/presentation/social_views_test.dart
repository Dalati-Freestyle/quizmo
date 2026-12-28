/// Reactions and chat on the player device (#106, #112): the chat is off by
/// default per device and paused while players have to answer.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/settings/chat_settings.dart';
import 'package:quizmo/presentation/spectator/tv_social.dart';

const _start = 1700000000000000;

Future<(PlayerSessionCubit, List<QuizEngineEvent>)> _pump(
  WidgetTester tester,
  GameState game, {
  bool chatVisible = false,
  List<ChatEntry> chat = const [],
  List<ChatEntry> teamChat = const [],
}) async {
  tester.view.physicalSize = const Size(800, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  ChatSettings.useSettings(ChatSettings(initial: chatVisible));
  final sent = <QuizEngineEvent>[];
  final snapshots = StreamController<GameState>.broadcast();
  addTearDown(snapshots.close);
  final cubit = PlayerSessionCubit.local(
    playerId: 'p',
    initialGame: game,
    snapshots: snapshots.stream,
    send: sent.add,
    now: () => _start,
    initialChat: chat,
    teamChat: () => teamChat,
  );
  addTearDown(cubit.close);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: BlocProvider.value(
          value: cubit,
          child: BlocBuilder<PlayerSessionCubit, PlayerSessionState>(
            builder: (context, state) => PlayerGameColumn(state: state),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return (cubit, sent);
}

void main() {
  const players = {'p': Player(id: 'p', name: 'Ada')};

  testWidgets('chat is hidden until switched on, reactions are sent', (
    tester,
  ) async {
    final (_, sent) = await _pump(
      tester,
      const GameState(hostTimeMicros: _start, players: players),
    );
    expect(find.byKey(const ValueKey('chat-input')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('reaction-clap')));
    expect(sent.whereType<ReactEvent>().single.reaction, Reaction.clap);
    await tester.tap(find.byKey(const ValueKey('chat-toggle')));
    await tester.pump();
    expect(find.byKey(const ValueKey('chat-input')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('chat-input')), 'Hallo');
    await tester.tap(find.byKey(const ValueKey('chat-send')));
    expect(sent.whereType<PostChatEvent>().single.text, 'Hallo');
  });

  testWidgets('the field keeps the focus after sending (#130, #133)', (
    tester,
  ) async {
    final (_, sent) = await _pump(
      tester,
      const GameState(hostTimeMicros: _start, players: players),
      chatVisible: true,
    );
    final input = find.byKey(const ValueKey('chat-input'));
    await tester.enterText(input, 'Eins');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(sent.whereType<PostChatEvent>().single.text, 'Eins');
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    await tester.enterText(input, 'Zwei');
    await tester.tap(find.byKey(const ValueKey('chat-send')));
    await tester.pump();
    expect(sent.whereType<PostChatEvent>().last.text, 'Zwei');
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
  });

  testWidgets('an emptied chat marks its next message as unread', (
    tester,
  ) async {
    const game = GameState(hostTimeMicros: _start, players: players);
    ChatEntry entry(int i) => ChatEntry(
      id: 'c$i',
      playerId: 'b',
      name: 'Bob',
      text: 'Nr. $i',
      atMicros: _start + i,
    );
    final chat = StreamController<List<ChatEntry>>.broadcast();
    addTearDown(chat.close);
    ChatSettings.useSettings(ChatSettings(initial: false));
    final cubit = PlayerSessionCubit.local(
      playerId: 'p',
      initialGame: game,
      snapshots: const Stream.empty(),
      send: (_) {},
      now: () => _start,
      chat: chat.stream,
      initialChat: [for (var i = 0; i < 4; i++) entry(i)],
    );
    addTearDown(cubit.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider.value(
            value: cubit,
            child: BlocBuilder<PlayerSessionCubit, PlayerSessionState>(
              builder: (context, state) => PlayerGameColumn(state: state),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    bool unread() => tester
        .widget<Badge>(
          find.descendant(
            of: find.byKey(const ValueKey('chat-toggle')),
            matching: find.byType(Badge),
          ),
        )
        .isLabelVisible;
    expect(unread(), isFalse);
    // The lobby moves on to the next quiz.
    chat.add(const []);
    await tester.pumpAndSettle();
    expect(unread(), isFalse);
    chat.add([entry(9)]);
    await tester.pumpAndSettle();
    expect(unread(), isTrue);
  });

  testWidgets('links ask before they open and show the address (#130)', (
    tester,
  ) async {
    await _pump(
      tester,
      const GameState(hostTimeMicros: _start, players: players),
      chatVisible: true,
      chat: const [
        ChatEntry(
          id: 'c1',
          playerId: 'x',
          name: 'Bea',
          text: 'Schau: https://example.org/a?b=1.',
          atMicros: _start,
        ),
      ],
    );
    final text = find.textContaining('example.org', findRichText: true);
    expect(text, findsOneWidget);
    // Tap on the link part of the rich text.
    await tester.tapOnText(find.textRange.ofSubstring('example.org/a'));
    await tester.pumpAndSettle();
    expect(find.text('Link öffnen?'), findsOneWidget);
    expect(find.text('https://example.org/a?b=1'), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(find.text('Link öffnen?'), findsNothing);
  });

  testWidgets('the chat list can be made higher and lower (#134)', (
    tester,
  ) async {
    await _pump(
      tester,
      const GameState(hostTimeMicros: _start, players: players),
      chatVisible: true,
    );
    final settings = ChatSettings.instance;
    expect(settings.height.value, ChatSettings.defaultHeight);
    await tester.tap(find.byKey(const ValueKey('chat-larger')));
    await tester.pump();
    expect(settings.height.value, ChatSettings.defaultHeight + 60);
    await tester.drag(
      find.byKey(const ValueKey('chat-resize')),
      const Offset(0, 100),
    );
    await tester.pump();
    expect(settings.height.value, ChatSettings.defaultHeight - 40);
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byKey(const ValueKey('chat-smaller')));
    }
    expect(settings.height.value, ChatSettings.minHeight);
  });

  testWidgets('during a question the chat is paused', (tester) async {
    final (_, sent) = await _pump(
      tester,
      const GameState(
        hostTimeMicros: _start,
        players: players,
        round: RoundState(
          question: TrueFalseQuestion(id: 'q', prompt: 'Q?'),
          status: RoundStatus.acceptingAnswers,
          startedAtHostMicros: _start,
        ),
      ),
      chatVisible: true,
    );
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('chat-input')),
    );
    expect(field.enabled, isFalse);
    expect(find.text('Chat ist während der Frage pausiert.'), findsOneWidget);
    // Closed reactions take no room while answering.
    expect(find.byKey(const ValueKey('reaction-clap')), findsNothing);
    expect(sent, isEmpty);
  });

  testWidgets('the TV lets reactions rise and fade', (tester) async {
    final reactions = StreamController<List<Reaction>>.broadcast();
    addTearDown(reactions.close);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: ReactionOverlay(reactions: reactions.stream),
        ),
      ),
    );
    reactions.add(const [Reaction.fire, Reaction.laugh]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('🔥'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('🔥'), findsNothing);
  });

  group('team chat (#189)', () {
    GameState game({bool chat = true, bool team = true, bool busy = true}) =>
        GameState(
          hostTimeMicros: _start,
          mode: const TeamMode(),
          teams: const {'t': Team(id: 't', name: 'Rot')},
          players: const {'p': Player(id: 'p', name: 'Ada', teamId: 't')},
          chatEnabled: chat,
          teamChat: team,
          round: busy
              ? const RoundState(
                  question: TrueFalseQuestion(id: 'q', prompt: '?'),
                  status: RoundStatus.acceptingAnswers,
                )
              : RoundState.idle,
        );
    const entry = ChatEntry(
      id: 'c1',
      playerId: 'x',
      name: 'Linus',
      text: 'Ich sage wahr',
      atMicros: _start,
      teamId: 't',
    );
    final input = find.byKey(const ValueKey('chat-input'));

    testWidgets('open during a question; texts stay in their channel', (
      tester,
    ) async {
      final (_, sent) = await _pump(
        tester,
        game(),
        chatVisible: true,
        teamChat: [entry],
      );
      // The chat for everybody is paused and stays picked by itself.
      expect(tester.widget<TextField>(input).enabled, isFalse);
      expect(find.textContaining('Ich sage wahr'), findsNothing);
      await tester.ensureVisible(find.text('Nur mein Team'));
      await tester.tap(find.text('Nur mein Team'));
      await tester.pump();
      expect(find.textContaining('Ich sage wahr'), findsOneWidget);
      await tester.enterText(input, 'Geheim');
      // Switching channels never carries the text over.
      await tester.tap(find.text('Alle'));
      await tester.pump();
      expect(tester.widget<TextField>(input).controller!.text, isEmpty);
      await tester.tap(find.text('Nur mein Team'));
      await tester.pump();
      expect(tester.widget<TextField>(input).controller!.text, 'Geheim');
      await tester.tap(find.byKey(const ValueKey('chat-send')));
      final post = sent.whereType<PostChatEvent>().single;
      expect((post.text, post.toTeam), ('Geheim', true));
    });

    testWidgets('alone when the chat for everybody is off', (tester) async {
      await _pump(tester, game(chat: false), chatVisible: true);
      expect(find.byKey(const ValueKey('chat-channel')), findsNothing);
      expect(tester.widget<TextField>(input).enabled, isTrue);
      expect(find.text('Nachricht an dein Team'), findsOneWidget);
    });

    testWidgets('gone when the host switches it off', (tester) async {
      await _pump(tester, game(team: false, busy: false), chatVisible: true);
      expect(find.byKey(const ValueKey('chat-channel')), findsNothing);
      expect(find.text('Nachricht an alle'), findsOneWidget);
    });
  });
}
