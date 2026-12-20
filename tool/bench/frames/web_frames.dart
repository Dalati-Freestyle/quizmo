/// Frame benchmark of the web player (#120 follow-up): JavaScript against
/// WebAssembly. Plays a simulated quiz (bots and the autopilot of the quiz
/// preview) and shows real views one after another while it records every
/// frame:
///
/// * `player`: the player's phone view (`LocalPlayerBoard`) of a running quiz,
/// * `tv`: the TV canvas (`TvCanvas`) of the same game,
/// * `scroll`: a long list scrolled up and down at the speed of a swipe,
/// * `decode`: no frames, the time to decode a 120-player snapshot (what a
///   player does on every broadcast).
///
/// Build it twice and serve it with `tool/bench/serve_web.dart`:
///
/// ```text
/// flutter build web --release -t tool/bench/frames/web_frames.dart -o build/frames-js
/// flutter build web --release --wasm -t tool/bench/frames/web_frames.dart -o build/frames-wasm
/// ```
///
/// The result is `window.__bench` (JSON) once `window.__benchDone` is true;
/// `tool/bench/frames/run_frames.mjs` drives it with an emulated Android phone.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/simulation/bot_decisions.dart';
import 'package:quizmo/core/simulation/preview_session.dart';
import 'package:quizmo/presentation/common/quizmo_theme.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/spectator/tv_canvas.dart';
import 'package:web/web.dart' as web;

const _scenes = ['player', 'tv', 'scroll'];

Duration get _sceneLength => Duration(
  seconds: int.tryParse(Uri.base.queryParameters['secs'] ?? '') ?? 20,
);

/// The first frames of a scene build it; they are not counted.
const _warmup = Duration(seconds: 3);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _BenchApp());
}

Quiz _quiz() {
  AnswerOption o(String id, String label) => AnswerOption(id: id, label: label);
  final questions = <Question>[
    for (var i = 0; i < 12; i++) ...[
      MultipleChoiceQuestion(
        id: 'mc$i',
        prompt:
            '**Frage ${i + 1}:** Welche Stadt liegt am weitesten im Norden? '
            'Eine etwas längere Frage, damit der Text umbricht.',
        timeLimit: const Duration(seconds: 6),
        options: [
          o('a', 'Hamburg'),
          o('b', 'München'),
          o('c', 'Köln'),
          o('d', 'Stuttgart'),
        ],
        correctOptionId: 'a',
      ),
      OrderingQuestion(
        id: 'or$i',
        prompt: 'Sortiere nach Einwohnerzahl, die größte zuerst.',
        timeLimit: const Duration(seconds: 6),
        items: [o('a', 'Berlin'), o('b', 'Hamburg'), o('c', 'München')],
        correctOrder: const ['a', 'b', 'c'],
      ),
      TrueFalseQuestion(
        id: 'tf$i',
        prompt: 'Der Rhein ist länger als die Elbe.',
        timeLimit: const Duration(seconds: 6),
        correctAnswer: true,
      ),
    ],
  ];
  return Quiz(
    id: 'frames',
    name: 'Frame-Messung',
    description: 'Simuliertes Spiel',
    category: 'Bench',
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    questions: questions,
  );
}

/// One recorded frame, in microseconds.
typedef _Frame = ({int build, int raster, int total, int vsyncGap});

class _BenchApp extends StatefulWidget {
  const _BenchApp();

  @override
  State<_BenchApp> createState() => _BenchAppState();
}

class _BenchAppState extends State<_BenchApp> {
  late final PreviewSession _session;
  late final PlayerSessionCubit _player;
  Timer? _ticker;
  bool _busy = false;
  int _scene = -1;
  bool _recording = false;
  int? _lastVsync;
  final _frames = <String, List<_Frame>>{};
  final _marks = <String, Map<String, double>>{};
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _session = PreviewSession(_quiz(), seed: 7);
    final id = _session.addParticipant(name: 'Ich');
    for (var i = 0; i < 40; i++) {
      _session.addParticipant(
        name: 'Bot ${i + 1}',
        bot: BotSettings(accuracy: 0.6, minDelayMs: 300, maxDelayMs: 4000),
      );
    }
    _player = PlayerSessionCubit.local(
      playerId: id,
      initialGame: _session.guestGame,
      snapshots: _session.guestSnapshots,
      send: _session.send,
      now: () => _session.clock.nowMicros,
      answers: () => _session.answersOf(id),
    );
    _session.send(const StartGameEvent());
    _session.engine.autopilot.start(
      const AutopilotSettings(
        pauseBeforeQuestion: Duration(seconds: 1),
        pauseAfterReveal: Duration(seconds: 2),
        openAnswerTime: Duration(seconds: 6),
      ),
    );
    _ticker = Timer.periodic(const Duration(milliseconds: 50), (_) async {
      if (_busy) return;
      _busy = true;
      await _session.advance(const Duration(milliseconds: 50));
      _busy = false;
    });
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    unawaited(_run());
  }

  void _onTimings(List<ui.FrameTiming> timings) {
    if (!_recording || _scene < 0) return;
    final list = _frames.putIfAbsent(_scenes[_scene], () => []);
    for (final t in timings) {
      final vsync = t.timestampInMicroseconds(ui.FramePhase.vsyncStart);
      list.add((
        build: t.buildDuration.inMicroseconds,
        raster: t.rasterDuration.inMicroseconds,
        total: t.totalSpan.inMicroseconds,
        vsyncGap: _lastVsync == null ? 0 : vsync - _lastVsync!,
      ));
      _lastVsync = vsync;
    }
  }

  Future<void> _run() async {
    for (var i = 0; i < _scenes.length; i++) {
      setState(() {
        _scene = i;
        _recording = false;
        _lastVsync = null;
      });
      if (_scenes[i] == 'scroll') unawaited(_scrollAround());
      await Future<void>.delayed(_warmup);
      _recording = true;
      final start = web.window.performance.now();
      await Future<void>.delayed(_sceneLength);
      _recording = false;
      _marks[_scenes[i]] = {
        'start': start,
        'end': web.window.performance.now(),
      };
    }
    final decode = _decodeBench();
    _ticker?.cancel();
    final result = jsonEncode({
      'renderer': const bool.fromEnvironment('dart.tool.dart2wasm')
          ? 'wasm'
          : 'js',
      'marks': _marks,
      'frames': {
        for (final entry in _frames.entries)
          entry.key: [
            for (final f in entry.value)
              [f.build, f.raster, f.total, f.vsyncGap],
          ],
      },
      'decode': decode,
    });
    globalContext.setProperty('__bench'.toJS, result.toJS);
    globalContext.setProperty('__benchDone'.toJS, true.toJS);
  }

  /// Decodes a snapshot of a 120-player game as a player does on every
  /// broadcast; milliseconds per decode.
  Map<String, Object> _decodeBench() {
    final game = _session.guestGame;
    var big = game;
    final players = {...game.players};
    for (var i = 0; i < 120 - players.length; i++) {
      final p = Player(id: 'extra$i', name: 'Gast $i');
      players[p.id] = p;
    }
    big = game.copyWith(players: players);
    final encoded = jsonEncode(big.toJson());
    const runs = 60;
    final watch = Stopwatch()..start();
    for (var i = 0; i < runs; i++) {
      GameState.fromJson(jsonDecode(encoded) as Map<String, Object?>);
    }
    watch.stop();
    return {
      'bytes': encoded.length,
      'msPerDecode': watch.elapsedMicroseconds / runs / 1000,
    };
  }

  Future<void> _scrollAround() async {
    await WidgetsBinding.instance.endOfFrame;
    var down = true;
    while (mounted && _scenes[_scene] == 'scroll') {
      if (!_scroll.hasClients) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        continue;
      }
      // About the speed of a quick swipe on a phone.
      await _scroll.animateTo(
        down ? 4000 : 0,
        duration: const Duration(milliseconds: 2500),
        curve: Curves.easeInOut,
      );
      down = !down;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    unawaited(_player.close());
    unawaited(_session.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildQuizmoTheme(Brightness.dark),
    localizationsDelegates: const [AppLocalizations.delegate],
    home: Scaffold(body: _body()),
  );

  Widget _body() => switch (_scene < 0 ? 'player' : _scenes[_scene]) {
    'tv' => StreamBuilder<GameState>(
      stream: _session.guestSnapshots,
      builder: (context, _) => TvCanvas(
        serverName: 'Bench',
        game: _session.guestGame.copyWith(
          hostTimeMicros: _session.clock.nowMicros,
        ),
        joinUri: Uri.parse('https://bench.invalid'),
      ),
    ),
    'scroll' => ListView.builder(
      controller: _scroll,
      itemCount: 2000,
      itemBuilder: (context, i) => Card(
        child: ListTile(
          leading: CircleAvatar(child: Text('${i % 100}')),
          title: Text('Spieler ${i + 1}'),
          subtitle: Text('${(i * 37) % 1000} Punkte · Team ${i % 8 + 1}'),
          trailing: const Icon(Icons.chevron_right),
        ),
      ),
    ),
    _ => SafeArea(
      child: BlocProvider.value(
        value: _player,
        child: const LocalPlayerBoard(),
      ),
    ),
  };
}
