/// Renders the pictures of the README from the real app (#237):
///
/// ```text
/// dart run tool/readme_images.dart
/// ```
///
/// Not a regression test: the name has no `_test`, so no suite runs it. Every
/// picture shows real views with a made-up game, an example address and a
/// drawn stand-in for a meme template.
library;

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/backend/server_contract.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/simulation/preview_session.dart';
import 'package:quizmo/core/sync/clock.dart';
import 'package:quizmo/presentation/common/app_look.dart';
import 'package:quizmo/presentation/common/quizmo_theme.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_host.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/quizmaster/editor/quiz_editor_page.dart';
import 'package:quizmo/presentation/quizmaster/host_dashboard_page.dart';
import 'package:quizmo/presentation/quizmaster/host_server_cubit.dart';
import 'package:quizmo/presentation/spectator/tv_canvas.dart';

import '../helpers/memory_recovery_store.dart';
import '../helpers/mock_lan_discovery.dart';
import 'design_shots.dart';

const _phone = Size(390, 844);
const _tv = Size(1920, 1080);
final _joinUri = Uri.parse('http://192.168.1.42:8080');

const _bears = Team(id: 't1', name: 'Quizzly Bears', colorValue: 0xFF1B9E8F);
const _pandas = Team(id: 't2', name: 'Red Pandas', colorValue: 0xFFC0392B);
const _storm = Team(id: 't3', name: 'Brain Storm', colorValue: 0xFF8E5BD6);

final _quiz = Quiz(
  id: 'pub',
  name: 'Friday pub quiz',
  description: 'Five rounds for the living room.',
  category: 'General knowledge',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  teams: const [_bears, _pandas, _storm],
  questions: const [
    MultipleChoiceQuestion(
      id: 'q1',
      prompt: 'What is the capital of Australia?',
      category: 'Geography',
      options: [
        AnswerOption(id: 'a', label: 'Sydney'),
        AnswerOption(id: 'b', label: 'Canberra'),
        AnswerOption(id: 'c', label: 'Melbourne'),
        AnswerOption(id: 'd', label: 'Perth'),
      ],
      correctOptionId: 'b',
    ),
    TrueFalseQuestion(
      id: 'q2',
      prompt: 'Honey never spoils.',
      category: 'Food',
      correctAnswer: true,
    ),
    EstimationQuestion(
      id: 'q3',
      prompt: 'How high is Mount Everest?',
      category: 'Geography',
      correctValue: 8849,
      unit: 'm',
      minAccepted: 8800,
      maxAccepted: 8900,
    ),
    BuzzerQuestion(
      id: 'q4',
      prompt: 'Which planet is known as the Red Planet?',
      category: 'Space',
      expectedAnswer: 'Mars',
    ),
    OrderingQuestion(
      id: 'q5',
      prompt: 'Sort these inventions from oldest to newest.',
      category: 'History',
      items: [
        AnswerOption(id: 'w', label: 'Wheel'),
        AnswerOption(id: 'p', label: 'Printing press'),
        AnswerOption(id: 's', label: 'Steam engine'),
        AnswerOption(id: 't', label: 'Telephone'),
      ],
      correctOrder: ['w', 'p', 's', 't'],
    ),
  ],
);

/// Name and team of everybody who plays.
const _people = [
  ('Ada', 't1'),
  ('Linus', 't1'),
  ('Grace', 't2'),
  ('Alan', 't2'),
  ('Margaret', 't3'),
];

Widget _app(Widget home) => AppLook(
  style: LookStyle.circus,
  brightness: Brightness.dark,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: buildQuizmoTheme(Brightness.dark),
    home: home,
  ),
);

/// Writes what [widget] shows to `docs/images/<name>.png`; [prepare] brings
/// the page into its state first.
Future<void> _picture(
  WidgetTester tester,
  String name,
  Widget widget, {
  required Size size,
  Future<void> Function()? prepare,
}) async {
  await loadDesignFonts();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(widget));
  await _settle(tester);
  await prepare?.call();
  // Pop-ups that greet a new question are gone after this.
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  // Pictures are decoded on real futures.
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate()) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pump(const Duration(milliseconds: 600));
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../../docs/images/$name.png'),
  );
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

/// Lets real futures (storage, decoding) and the frames after them happen.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
}

MultipleChoiceAnswer _choice(String player, String option, int atMicros) =>
    MultipleChoiceAnswer(
      playerId: player,
      questionId: 'q1',
      clientTimestampMicros: atMicros,
      clockOffsetMicros: 0,
      optionId: option,
    );

/// Shows [game] to [playerId] on the real player page.
Future<void> _phonePicture(
  WidgetTester tester,
  String name, {
  required PreviewSession session,
  required String playerId,
  Future<void> Function()? prepare,
}) => _picture(
  tester,
  name,
  const PlayerPage(),
  size: _phone,
  prepare: () async {
    tester
        .element(find.byType(Scaffold).first)
        .read<PlayerSessionCubit>()
        .emit(
          PlayerSessionState(
            status: QuizClientStatus.connected,
            playerId: playerId,
            serverName: session.quiz.name,
            game: session.guestGameFor(playerId),
            // The clock of the simulated game.
            clockOffsetMicros: steadyNowMicros() - session.clock.nowMicros,
          ),
        );
    await _settle(tester);
    await prepare?.call();
  },
);

/// A cat drawn with circles and triangles: Quizmo ships no templates.
MemeImage _cat(String name, img.Color background) {
  const scale = 4;
  final canvas = img.Image(width: 640 * scale, height: 480 * scale)
    ..clear(background);
  int s(num value) => (value * scale).round();
  final grey = img.ColorRgb8(90, 90, 100);
  final white = img.ColorRgb8(255, 255, 255);
  final black = img.ColorRgb8(28, 26, 30);
  final pink = img.ColorRgb8(240, 130, 150);
  void circle(num x, num y, num r, img.Color color) =>
      img.fillCircle(canvas, x: s(x), y: s(y), radius: s(r), color: color);
  void shape(List<(num, num)> points, img.Color color) => img.fillPolygon(
    canvas,
    vertices: [for (final (x, y) in points) img.Point(s(x), s(y))],
    color: color,
  );
  void line(num x1, num y1, num x2, num y2) => img.drawLine(
    canvas,
    x1: s(x1),
    y1: s(y1),
    x2: s(x2),
    y2: s(y2),
    color: black,
    thickness: s(3),
  );
  shape([(196, 236), (212, 92), (292, 160)], grey);
  shape([(444, 236), (428, 92), (348, 160)], grey);
  circle(320, 270, 132, grey);
  for (final x in [272, 372]) {
    circle(x, 246, 30, white);
    circle(x - 8, 252, 13, black);
  }
  shape([(306, 296), (334, 296), (320, 314)], pink);
  line(320, 314, 300, 338);
  line(320, 314, 340, 338);
  for (final (y1, y2) in [(276, 292), (314, 312)]) {
    line(132, y1, 232, y2);
    line(508, y1, 408, y2);
  }
  return MemeImage(
    asset: MediaAsset.upload(
      Uint8List.fromList(
        img.encodePng(
          img.copyResize(
            canvas,
            width: 1280,
            interpolation: img.Interpolation.average,
          ),
        ),
      ),
      'png',
    ),
    name: name,
    boxes: const [
      MemeTextBox(left: 0.05, top: 0.03, right: 0.95, bottom: 0.21),
      MemeTextBox(left: 0.05, top: 0.8, right: 0.95, bottom: 0.98),
    ],
  );
}

void main() {
  setUp(mockLanDiscoveryUnavailable);

  testWidgets('quiz', (tester) async {
    final session = PreviewSession(_quiz);
    addTearDown(session.close);
    final ids = [
      for (final (name, team) in _people)
        session.addParticipant(name: name, teamId: team),
    ];
    await tester.runAsync(session.flush);
    await _picture(
      tester,
      'tv-lobby',
      Scaffold(
        body: TvCanvas(game: session.guestGame, joinUri: _joinUri),
      ),
      size: _tv,
    );

    session
      ..send(const StartGameEvent())
      ..send(
        CorrectScoreEvent(
          requestId: 'r1',
          playerId: ids[0],
          delta: 25,
          reason: 'Example',
        ),
      )
      ..send(
        CorrectScoreEvent(
          requestId: 'r2',
          playerId: ids[2],
          delta: 10,
          reason: 'Example',
        ),
      )
      ..send(const StartRoundEvent('q1'));
    await tester.runAsync(session.flush);
    await tester.runAsync(() => session.advance(const Duration(seconds: 6)));
    await _phonePicture(
      tester,
      'player-phone',
      session: session,
      playerId: ids[4],
    );
    session.send(
      SubmitAnswerEvent(_choice(ids[0], 'b', session.clock.nowMicros)),
    );
    await tester.runAsync(session.flush);
    await _picture(
      tester,
      'tv-stage',
      Scaffold(
        body: TvCanvas(game: session.guestGame, joinUri: _joinUri),
      ),
      size: _tv,
    );
  });

  testWidgets('host dashboard', (tester) async {
    await _picture(
      tester,
      'host-dashboard',
      HostDashboardPage(quiz: _quiz, recoveryStore: MemoryRecoveryStore()),
      size: const Size(1600, 1000),
      prepare: () async {
        final page = tester.state<HostDashboardPageState>(
          find.byType(HostDashboardPage),
        );
        final engine = page.engine;
        for (final (index, (name, team)) in _people.indexed) {
          engine.resumeTokenHashes['p$index'] = '$index' * 64;
          engine.add(
            PlayerJoinedEvent(
              Player(
                id: 'p$index',
                name: name,
                teamId: team,
                roundTripMicros: 9000 + index * 4300,
              ),
            ),
          );
        }
        engine
          ..add(const StartGameEvent())
          ..add(
            const CorrectScoreEvent(
              requestId: 'r1',
              playerId: 'p0',
              delta: 25,
              reason: 'Example',
            ),
          )
          ..add(
            const CorrectScoreEvent(
              requestId: 'r2',
              playerId: 'p2',
              delta: 10,
              reason: 'Example',
            ),
          )
          ..add(const StartRoundEvent('q1'));
        await _settle(tester);
        final now = engine.state.game.round.startedAtHostMicros! + 1000;
        engine
          ..add(SubmitAnswerEvent(_choice('p0', 'b', now)))
          ..add(SubmitAnswerEvent(_choice('p2', 'a', now)));
        // As with a running server, at an example address.
        tester
            .element(find.byType(Scaffold).last)
            .read<HostServerCubit>()
            .emit(
              const HostServerState(
                status: HostServerStatus.running,
                endpoint: ServerEndpoint(
                  port: 8080,
                  addresses: ['192.168.1.42'],
                ),
                servesWebClient: true,
              ),
            );
        await _settle(tester);
        // "Linus connected." and its followers.
        ScaffoldMessenger.of(tester.element(find.byType(Scaffold).last))
            .clearSnackBars();
      },
    );
  });

  testWidgets('editor', (tester) async {
    var id = 0;
    await _picture(
      tester,
      'editor',
      QuizEditorPage(
        repository: InMemoryQuizRepository(),
        quiz: _quiz,
        createId: () => 'id${id++}',
      ),
      size: const Size(1400, 900),
    );
  });

  testWidgets('meme party', (tester) async {
    final access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    var (library, created) = const MemeLibrary().createSet('Cats');
    library = library.addToSet(created.id, [
      _cat('pink', img.ColorRgb8(245, 160, 190)),
      _cat('yellow', img.ColorRgb8(255, 196, 84)),
      _cat('blue', img.ColorRgb8(150, 200, 240)),
    ]);
    library = (await tester.runAsync(() => access.update((_) => library)))!;
    final quiz = Quiz(
      id: 'memes',
      name: 'Meme night',
      description: 'Captions for cats.',
      category: 'Memes',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      format: MemeFormat(
        sets: [library.sets[created.id]!.ref],
        rounds: 3,
        writeSeconds: 90,
      ),
    );
    final session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
    addTearDown(session.close);
    final ids = [
      for (final name in ['Anna', 'Ben', 'Cleo'])
        session.addParticipant(name: name),
    ];
    session
      ..send(const StartGameEvent())
      // The test engine has no emoji font, only empty boxes.
      ..send(const SetReactionPolicyEvent(ReactionPolicy.off))
      ..send(const StartMemeRoundEvent());
    await tester.runAsync(session.flush);
    await _phonePicture(
      tester,
      'meme-party-player',
      session: session,
      playerId: ids[0],
      prepare: () async {
        await tester.enterText(
          find.byKey(const ValueKey('meme-text-1')),
          '"Last question!" (again)',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await _settle(tester);
      },
    );
    for (final id in ids) {
      session.send(
        SubmitMemeEvent(
          playerId: id,
          entry: MemeEntry(
            imageId: session.engine.state.game.meme!.assignments[id]!,
            texts: const ['My team: we got this', 'Also my team: 0 points'],
          ),
        ),
      );
    }
    await tester.runAsync(session.flush);
    await _picture(
      tester,
      'meme-party-tv',
      Scaffold(
        body: TvCanvas(game: session.guestGame, joinUri: _joinUri),
      ),
      size: _tv,
    );
  });
}
