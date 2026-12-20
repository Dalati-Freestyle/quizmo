/// The short sounds of the game: the right one is requested at each moment,
/// with the device's volume, and never from a still preview. Widget tests have no
/// audio plugin, so a fake stands in for the player.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/presentation/common/game_sounds.dart';
import 'package:quizmo/presentation/common/media_playback.dart';
import 'package:quizmo/presentation/common/media_volume.dart';
import 'package:quizmo/presentation/common/sound_output_base.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/settings/sound_settings.dart';
import 'package:quizmo/presentation/spectator/spectator_session_cubit.dart';
import 'package:quizmo/presentation/spectator/tv_canvas.dart';
import 'package:quizmo/presentation/spectator/tv_page.dart';

import '../helpers/fake_sound_output.dart';

const _start = 1700000000000000;

const _question = TrueFalseQuestion(
  id: 'q',
  prompt: 'Q?',
  correctAnswer: true,
  timeLimit: Duration(seconds: 10),
);

GameState _lobby() => const GameState().copyWith(isStarted: true);

GameState _asked({Question question = _question, bool sounds = true}) =>
    GameState(
      isStarted: true,
      tvSounds: sounds,
      hostTimeMicros: _start,
      round: RoundState(
        status: RoundStatus.acceptingAnswers,
        question: question,
        startedAtHostMicros: _start,
      ),
    );

GameState _revealed() => _asked().copyWith(
  round: _asked().round.copyWith(status: RoundStatus.revealed),
);

void main() {
  late FakeSoundOutput player;
  late DateTime clock;
  final received = DateTime(2026, 1, 1, 20);

  setUp(() {
    player = FakeSoundOutput();
    SoundSettings.useSettings(SoundSettings(initial: true));
    clock = received;
  });

  SpectatorSessionState tv(
    GameState? game, {
    QuizClientStatus status = QuizClientStatus.connected,
  }) => SpectatorSessionState(
    status: status,
    game: game,
    snapshotReceivedAt: game == null ? null : received,
  );

  Future<void> show(
    WidgetTester tester,
    SpectatorSessionState state, {
    MediaVolume? volume,
    bool still = false,
  }) async {
    Widget sounds = GameSounds(
      game: state.game,
      connected: state.isConnected,
      hostNowMicros: () => state.hostNowMicros(clock),
      output: player,
      child: const SizedBox.shrink(),
    );
    if (volume != null) {
      sounds = MediaVolumeScope(volume: volume, child: sounds);
    }
    if (still) sounds = StillMedia(child: sounds);
    await tester.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: sounds),
    );
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  testWidgets('each moment requests its sound once', (tester) async {
    await show(tester, tv(null, status: QuizClientStatus.connecting));
    await show(tester, tv(_lobby()));
    expect(player.played, isEmpty, reason: 'the first snapshot is silent');

    final asked = _asked();
    await show(tester, tv(asked));
    expect(player.played, [('assets/sounds/question.wav', 1.0)]);
    // The same snapshot again (chat, Wi-Fi, a rebuild) repeats nothing.
    await show(tester, tv(asked));
    await show(tester, tv(asked).copyWith(deviceCheckActive: true));
    expect(player.names, ['question']);

    await show(tester, tv(_revealed()));
    expect(player.names, ['question', 'reveal']);
    await show(tester, tv(_revealed().copyWith(isFinished: true)));
    expect(player.names, ['question', 'reveal', 'winner']);

    await close(tester);
  });

  testWidgets('the first buzz of a buzzer round', (tester) async {
    const buzzer = BuzzerQuestion(id: 'b', prompt: 'B?', expectedAnswer: 'b');
    BuzzerPress press(String id) => BuzzerPress(
      playerId: id,
      questionId: 'b',
      clientTimestampMicros: _start,
      clockOffsetMicros: 0,
    );
    final open = _asked(question: buzzer);
    await show(tester, tv(_lobby()));
    await show(tester, tv(open));
    final first = open.copyWith(
      round: open.round.copyWith(buzzerQueue: [press('p')]),
    );
    await show(tester, tv(first));
    await show(
      tester,
      tv(
        first.copyWith(
          round: first.round.copyWith(buzzerQueue: [press('p'), press('r')]),
        ),
      ),
    );
    expect(player.names, ['question', 'buzz']);
    await close(tester);
  });

  testWidgets('a TV that joins or reconnects stays silent until the next '
      'moment', (tester) async {
    // Joins while the question runs.
    await show(tester, tv(_asked()));
    expect(player.played, isEmpty);
    await show(tester, tv(_revealed()));
    expect(player.names, ['reveal']);

    // The Wi-Fi drops; the TV keeps its last snapshot and comes back when
    // the next question is already on stage.
    final last = _revealed();
    await show(tester, tv(last));
    await show(tester, tv(last, status: QuizClientStatus.disconnected));
    await show(tester, tv(last, status: QuizClientStatus.connecting));
    await show(tester, tv(last));
    final next = _asked(
      question: const TrueFalseQuestion(
        id: 'q2',
        prompt: 'Next?',
        correctAnswer: false,
      ),
    );
    await show(tester, tv(next));
    expect(player.names, ['reveal'], reason: 'missed, not replayed');
    await show(
      tester,
      tv(
        next.copyWith(round: next.round.copyWith(status: RoundStatus.revealed)),
      ),
    );
    expect(player.names, ['reveal', 'reveal']);
    await close(tester);
  });

  testWidgets('the last five seconds tick once a second', (tester) async {
    Future<void> wait(int milliseconds) async {
      clock = clock.add(Duration(milliseconds: milliseconds));
      await tester.pump(Duration(milliseconds: milliseconds));
    }

    await show(tester, tv(_lobby()));
    await show(tester, tv(_asked()));
    expect(player.names, ['question']);
    // Ten seconds on the clock: nothing for the first five.
    for (var i = 0; i < 24; i++) {
      await wait(200);
    }
    expect(player.names, ['question']);
    for (var i = 0; i < 26; i++) {
      await wait(200);
    }
    expect(player.names, ['question', ...List.filled(5, 'tick')]);
    // Time is up: no more ticks, and none after the answers closed.
    for (var i = 0; i < 10; i++) {
      await wait(200);
    }
    await show(tester, tv(_revealed()));
    await wait(1000);
    expect(player.names, ['question', ...List.filled(5, 'tick'), 'reveal']);
    await close(tester);
  });

  testWidgets('follows the volume of the TV and the host setting', (
    tester,
  ) async {
    final volume = MediaVolume()..setLevel(0.25);
    addTearDown(volume.dispose);
    await show(tester, tv(_lobby()), volume: volume);
    await show(tester, tv(_asked()), volume: volume);
    expect(player.played, [('assets/sounds/question.wav', 0.25)]);

    volume.toggleMute();
    await tester.pump();
    await show(tester, tv(_revealed()), volume: volume);
    expect(player.names, ['question'], reason: 'muted TV');

    volume.toggleMute();
    await tester.pump();
    final off = _revealed().copyWith(tvSounds: false, isFinished: true);
    await show(tester, tv(off), volume: volume);
    expect(player.names, ['question'], reason: 'switched off');
    await close(tester);
  });

  testWidgets('stays away while media of the question play by themselves', (
    tester,
  ) async {
    const audio = TrueFalseQuestion(
      id: 'a',
      prompt: 'Which song?',
      correctAnswer: true,
      timeLimit: Duration(seconds: 3),
      media: [
        AudioAttachment(
          asset: MediaAsset(id: 'song', mimeType: 'audio/mpeg'),
        ),
      ],
    );
    final playing = _asked(question: audio);
    expect(tvPlaysMedia(playing), isTrue);
    expect(tvPlaysMedia(playing.copyWith(tvMediaPaused: true)), isFalse);
    expect(tvPlaysMedia(_asked()), isFalse);

    await show(tester, tv(_lobby()));
    await show(tester, tv(playing));
    for (var i = 0; i < 20; i++) {
      clock = clock.add(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(player.played, isEmpty, reason: 'neither start nor ticks');
    // Without solution media the song stays on stage after the reveal.
    final revealed = playing.copyWith(
      round: playing.round.copyWith(status: RoundStatus.revealed),
    );
    await show(tester, tv(revealed));
    expect(player.played, isEmpty);
    // The next question has no media and is heard again.
    await show(tester, tv(_asked()));
    expect(player.names, ['question']);
    await close(tester);
  });

  testWidgets('a refused or failing playback is swallowed', (tester) async {
    player.fails = true;
    await show(tester, tv(_lobby()));
    await show(tester, tv(_asked()));
    await show(tester, tv(_revealed()));
    await tester.pump();
    expect(player.names, ['question', 'reveal']);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('a muted device is silent, unmuting plays the next moment', (
    tester,
  ) async {
    final settings = SoundSettings(initial: false);
    SoundSettings.useSettings(settings);
    addTearDown(() => SoundSettings.useSettings(SoundSettings(initial: true)));
    await show(tester, tv(_lobby()));
    await show(tester, tv(_asked()));
    expect(player.played, isEmpty);
    settings.enabled.value = true;
    await tester.pump();
    expect(player.played, isEmpty, reason: 'nothing is made up for');
    await show(tester, tv(_revealed()));
    expect(player.names, ['reveal']);
    await close(tester);
  });

  testWidgets('a locked browser is reported until it plays', (tester) async {
    final reports = <bool>[];
    Future<void> pump(GameState game) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaBlockReporter(
          onChanged: (_, blocked) => reports.add(blocked),
          child: GameSounds(
            game: game,
            connected: true,
            hostNowMicros: () => _start,
            output: player,
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    player.locked.value = true;
    await pump(_lobby());
    expect(reports, [true]);
    player.locked.value = false;
    expect(reports, [true, false]);
    // Nobody needs to know while the sounds are off.
    await pump(_lobby().copyWith(tvSounds: false));
    player.locked.value = true;
    expect(reports, [true, false]);
    await close(tester);
  });

  testWidgets('the host hears its own game', (tester) async {
    final created = <FakeSoundOutput>[];
    final before = soundOutputOverride;
    soundOutputOverride = () {
      created.add(FakeSoundOutput());
      return created.last;
    };
    addTearDown(() => soundOutputOverride = before);
    final engine = QuizEngineBloc(
      questionBank: const [
        TrueFalseQuestion(
          id: 'q',
          prompt: 'Q?',
          correctAnswer: true,
          timeLimit: Duration.zero,
        ),
      ],
      now: () => _start,
    );
    await tester.pumpWidget(
      HostSounds(engine: engine, child: const SizedBox.shrink()),
    );
    for (final event in const [
      StartGameEvent(),
      StartRoundEvent('q'),
      EndRoundEvent(),
      FinishQuizEvent(),
    ]) {
      engine.add(event);
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(created.single.names, ['question', 'reveal', 'winner']);
    await close(tester);
    expect(created.single.disposed, isTrue);
    await tester.runAsync(engine.close);
  });

  testWidgets('a still picture of the TV never sounds', (tester) async {
    await show(tester, tv(_lobby()), still: true);
    await show(tester, tv(_asked()), still: true);
    await show(tester, tv(_revealed()), still: true);
    expect(player.played, isEmpty);
    await close(tester);

    // The TV preview of the host does not even hold the sounds.
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: StillMedia(child: TvCanvas(game: _lobby())),
      ),
    );
    expect(find.byType(TvScreen), findsOneWidget);
    expect(find.byType(GameSounds), findsNothing);
    await close(tester);
  });

  testWidgets('the TV page plays through the injected player', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late _ScriptedClient client;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: TvPage(
          hostUri: Uri.parse('http://127.0.0.1:1'),
          clientFactory: (uri) => client = _ScriptedClient(uri),
          soundOutput: player,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(GameSounds), findsOneWidget);
    expect(player.played, isEmpty);

    // The screen says why it is silent, until somebody touches it.
    expect(find.byKey(const ValueKey('sound-locked')), findsNothing);
    player.locked.value = true;
    await tester.pump();
    expect(find.byKey(const ValueKey('sound-locked')), findsOneWidget);
    player.locked.value = false;
    await tester.pump();
    expect(find.byKey(const ValueKey('sound-locked')), findsNothing);

    client.send(
      _asked(
        question: const TrueFalseQuestion(
          id: 'q',
          prompt: 'Q?',
          correctAnswer: true,
          timeLimit: Duration.zero,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(player.names, ['question']);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(player.disposed, isTrue);
  });

  test('every sting has its sound file', () {
    expect(
      [for (final sting in TvSting.values) tvStingAsset(sting)],
      [
        'assets/sounds/question.wav',
        'assets/sounds/tick.wav',
        'assets/sounds/reveal.wav',
        'assets/sounds/buzz.wav',
        'assets/sounds/winner.wav',
      ],
    );
  });
}

/// A host that accepts the TV and sends the lobby; the test sends the rest.
class _ScriptedClient extends QuizClient {
  _ScriptedClient(Uri baseUri) : super(baseUri: baseUri);

  final _fakeStatuses = StreamController<QuizClientStatus>.broadcast();
  final _fakeGames = StreamController<GameState>.broadcast();

  void send(GameState game) => _fakeGames.add(game);

  @override
  Stream<QuizClientStatus> get statuses => _fakeStatuses.stream;

  @override
  Stream<GameState> get games => _fakeGames.stream;

  @override
  Future<void> watch({
    String? joinCode,
    Duration joinTimeout = const Duration(seconds: 10),
  }) async {
    _fakeStatuses.add(QuizClientStatus.connected);
    _fakeGames.add(const GameState().copyWith(isStarted: true));
  }

  @override
  Future<void> dispose() async {
    await _fakeStatuses.close();
    await _fakeGames.close();
    await super.dispose();
  }
}
