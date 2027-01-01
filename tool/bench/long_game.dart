/// How fast the host stays in a long game (#258): a real `EmbeddedServer`
/// that saves the game to a file, and six players on sockets.
///
/// ```text
/// dart run tool/bench/long_game.dart [--questions=N] [--media-kb=N] [--out=NAME]
///     --questions  multiple-choice and buzzer questions in turn (default 40)
///     --media-kb   size of the file of every question (default 400; 0 = none)
///     --jeopardy   a board with three teams; every question is buzzed for
///                  twice, and every judgment keeps the board for its undo
///     --media-in-files  the media stay in files until somebody asks (like in
///                  the meme library) instead of in memory (like in a quiz)
///     --out=NAME   writes docs/benchmarks/NAME.json
/// ```
/// Before the first question and after every tenth it measures how long one
/// save takes (checking, encoding, writing), how large it is, how long a
/// device waits from opening its socket until it is back in the game, and the
/// longest time the host was busy in one piece while a question was played.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/core/data/media_store_io.dart';
import 'package:quizmo/core/data/session_checkpoint.dart';
import 'package:quizmo/core/data/session_recovery.dart';
import 'package:quizmo/core/data/session_recovery_store_io.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';

const _players = 6;

Future<void> main(List<String> args) async {
  String? option(String name) {
    for (final arg in args) {
      if (arg.startsWith('--$name=')) return arg.substring(name.length + 3);
    }
    return null;
  }

  final questions = int.parse(option('questions') ?? '40');
  final mediaKb = int.parse(option('media-kb') ?? '400');
  final inFiles = args.contains('--media-in-files');
  final jeopardy = args.contains('--jeopardy');
  final folder = await Directory.systemTemp.createTemp('quizmo-long-game');
  final random = Random(258);

  MediaAttachment media(int index) {
    final bytes = Uint8List.fromList(
      List.generate(mediaKb * 1024, (_) => random.nextInt(256)),
    );
    final id = sha256.convert(bytes).toString();
    return ImageAttachment(
      asset: inFiles
          ? MediaAsset.stored(
              id: id,
              mimeType: 'image/jpeg',
              source: FileMediaSource(
                (File('${folder.path}/$id')..writeAsBytesSync(bytes)).path,
              ),
              sentAspectRatio: 1.5,
            )
          : MediaAsset.raw(
              id: id,
              mimeType: 'image/jpeg',
              bytes: bytes,
              sentAspectRatio: 1.5,
            ),
      caption: '',
    );
  }

  final bank = <Question>[
    for (var q = 0; q < questions; q++)
      if (q.isEven && !jeopardy)
        MultipleChoiceQuestion(
          id: 'q$q',
          prompt: 'Question $q with a prompt of ordinary length?',
          options: const [
            AnswerOption(id: 'a', label: 'First option'),
            AnswerOption(id: 'b', label: 'Second option'),
            AnswerOption(id: 'c', label: 'Third option'),
            AnswerOption(id: 'd', label: 'Fourth option'),
          ],
          correctOptionId: 'b',
          media: [if (mediaKb > 0) media(q)],
          timeLimit: const Duration(minutes: 5),
          scoringRule: const FixedPointsRule(correctPoints: 10),
        )
      else
        BuzzerQuestion(
          id: 'q$q',
          prompt: 'Buzzer question $q of ordinary length?',
          expectedAnswer: 'The answer',
          media: [if (mediaKb > 0) media(q)],
          timeLimit: const Duration(minutes: 5),
        ),
  ];
  final teams = [
    if (jeopardy)
      for (final id in ['a', 'b', 'c']) Team(id: 'team-$id', name: 'Team $id'),
  ];
  final board = JeopardyBoard(
    rowPoints: const [100, 200, 300, 400, 500],
    categories: [
      for (var c = 0; c < questions ~/ 5; c++)
        JeopardyCategory(
          name: 'Category $c',
          cells: [
            for (var row = 0; row < 5; row++)
              JeopardyCell(questionId: 'q${c * 5 + row}'),
          ],
        ),
    ],
  );
  final now = DateTime.now().toUtc();
  final quiz = Quiz(
    id: 'long-game',
    name: 'Long game',
    description: '',
    category: '',
    createdAt: now,
    updatedAt: now,
    questions: bank,
    teams: teams,
    format: jeopardy ? JeopardyFormat(board) : const StandardFormat(),
  );
  final engine = QuizEngineBloc(
    questionBank: bank,
    teams: quiz.teamsById,
    mode: jeopardy ? const TeamMode() : const SoloMode(),
    jeopardyBoard: jeopardy ? board : null,
    recoverySessionId: newRecoveryId(),
    answerCountdown: Duration.zero,
    autoContinueBuzzer: false,
  );
  final store = FileSessionRecoveryStore(Directory('${folder.path}/save'));
  var saves = 0;
  final recovery = SessionRecovery(engine: engine, quiz: quiz, store: store);
  await recovery.start();
  recovery.saves.listen((_) => saves++);
  final server = EmbeddedServer(engine: engine, serverName: 'Long game');
  final endpoint = await server.start(port: 0);
  final uri = Uri.parse('http://127.0.0.1:${endpoint.port}');

  final clients = [for (var p = 0; p < _players; p++) QuizClient(baseUri: uri)];
  for (final (index, client) in clients.indexed) {
    await client.connect(
      name: 'Player $index',
      teamId: jeopardy ? teams[index % 3].id : null,
      handshakeProbes: 1,
    );
  }

  Future<void> settle() async {
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await engine.persistRecovery!();
  }

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await settle();
  }

  double ms(num micros) => (micros / 10).round() / 100;
  double median(List<int> values) => ms((values..sort())[values.length ~/ 2]);

  // A timer that is late tells that the host was busy meanwhile.
  var busiest = 0;
  final tick = Stopwatch()..start();
  final ticker = Timer.periodic(const Duration(milliseconds: 1), (_) {
    busiest = max(busiest, tick.elapsedMicroseconds);
    tick.reset();
  });

  final results = <Map<String, Object?>>[];
  Future<void> measure(int played) async {
    final busy = busiest;
    final check = <int>[], encode = <int>[], save = <int>[], back = <int>[];
    final document = jsonEncode(quiz.toJson());
    final digest = sha256.convert(utf8.encode(document)).toString();
    var size = 0, savesBack = 0;
    for (var i = 0; i < 9; i++) {
      final snapshot = SessionCheckpoint(
        sessionId: engine.recoverySessionId!,
        quiz: quiz,
        game: engine.state.game.copyWith(hostTimeMicros: engine.hostNowMicros),
        savedAtMicros: DateTime.now().microsecondsSinceEpoch,
        resumeTokenHashes: Map.of(engine.resumeTokenHashes),
        accessState: engine.access.state,
      );
      final watch = Stopwatch()..start();
      snapshot.validate();
      check.add(watch.elapsedMicroseconds);
      watch.reset();
      size = snapshot.encode(quizDocument: document, quizDigest: digest).length;
      encode.add(watch.elapsedMicroseconds);
      watch.reset();
      await recovery.checkpoint();
      save.add(watch.elapsedMicroseconds);
    }
    for (final (index, client) in clients.indexed) {
      final id = client.playerId, token = client.resumeToken;
      await client.disconnect();
      await settle();
      saves = 0;
      final watch = Stopwatch()..start();
      await client.connect(
        name: 'Player $index',
        resumePlayerId: id,
        resumeToken: token,
        handshakeProbes: 0,
      );
      back.add(watch.elapsedMicroseconds);
      savesBack = max(savesBack, saves);
      await settle();
    }
    final result = {
      'played': played,
      'saveKb': (size / 1024).round(),
      'checkMs': median(check),
      'encodeMs': median(encode),
      'saveMs': median(save),
      'backInTheGameMs': median(back),
      'savesMeanwhile': savesBack,
      if (played > 0) 'busiestMs': ms(busy),
    };
    stdout.writeln(jsonEncode(result));
    results.add(result);
    tick.reset();
    busiest = 0;
  }

  await send(const StartGameEvent());
  await measure(0);
  for (final (index, question) in bank.indexed) {
    await send(StartRoundEvent(question.id));
    if (question is MultipleChoiceQuestion) {
      for (final client in clients) {
        client.submitChoice(questionId: question.id, optionId: 'b');
        await settle();
      }
    }
    if (question is BuzzerQuestion) {
      // One team is wrong, the next one right.
      for (final (turn, client) in clients.take(2).indexed) {
        await send(
          BuzzerPressEvent(
            BuzzerPress(
              playerId: client.playerId!,
              questionId: question.id,
              clientTimestampMicros: engine.hostNowMicros,
              clockOffsetMicros: 0,
            ),
          ),
        );
        await send(const LockBuzzerEvent());
        await send(JudgeBuzzerEvent(wasCorrect: turn == 1));
      }
    }
    if (engine.state.game.round.status != RoundStatus.revealed) {
      await send(const RevealRoundEvent());
    }
    if ((index + 1) % 10 == 0) await measure(index + 1);
  }
  ticker.cancel();
  if (option('out') case final out?) {
    File('docs/benchmarks/$out.json').writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({'date': DateTime.now().toIso8601String(), 'machine': '${Platform.operatingSystemVersion}, ${Platform.numberOfProcessors} threads', 'dart': Platform.version, 'questions': questions, 'mediaKb': mediaKb, 'players': _players, 'results': results})}\n',
    );
  }
  for (final client in clients) {
    await client.dispose();
  }
  await server.stop();
  await recovery.close();
  await engine.close();
  await folder.delete(recursive: true);
  exit(0);
}
