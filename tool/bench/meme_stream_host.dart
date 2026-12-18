/// Test host for meme pictures from the LAN host (#211): a real
/// `EmbeddedServer` with the packed web player, a Meme-Party of the sets in a
/// `*.quizmo-memes.zip` (stored like the app stores them, one file per
/// picture) and a small control port, so browsers, emulators and phones can
/// join as players while a script drives the party and measures.
///
/// ```text
/// dart run tool/bench/meme_stream_host.dart --zip=<file> [options]
///     --port=8080          the game (players open http://<this pc>:8080)
///     --control=8099       control port, local only
///     --stream=on|off      the experimental switch (default on)
///     --rerolls=10 --rounds=3 --write=600 --vote=600
/// ```
/// Control (`curl http://127.0.0.1:8099/<command>`): `state`, `start`,
/// `reroll?player=<id|all>&n=1`, `submit` (every player hands in its
/// template), `close`, `next`, `vote` (everybody rates the meme on stage),
/// `stream?on=1`, `reset`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/backend/zip_web_client_bundle.dart';
import 'package:quizmo/core/data/media_store_io.dart';
import 'package:quizmo/core/data/meme_archive_file.dart';
import 'package:quizmo/core/data/meme_import.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_server_store.dart' show memePartyState;

Future<void> main(List<String> args) async {
  String? option(String name, [String? orElse]) =>
      args
          .where((a) => a.startsWith('--$name='))
          .map((a) => a.substring(name.length + 3))
          .firstOrNull ??
      orElse;
  final zip = option('zip') ?? (throw ArgumentError('--zip=<file> fehlt'));
  final port = int.parse(option('port', '8080')!);
  final control = int.parse(option('control', '8099')!);
  final stream = option('stream', 'on') == 'on';

  final temp = await Directory.systemTemp.createTemp('quizmo-meme-host-');
  final store = FileMediaStore(() async => temp);
  final staging = (await store.createStaging())!;
  final watch = Stopwatch()..start();
  stdout.writeln('Lese $zip …');
  final archive = decodeMemeArchiveFile(zip, staging: staging);
  final library = applyMemeImport(
    const MemeLibrary(),
    planMemeImport(const MemeLibrary(), archive),
  );
  final sets = library.sets.values.toList();
  stdout.writeln(
    '${sets.length} Sets, ${library.images.length} Vorlagen in '
    '${watch.elapsed.inSeconds} s: ${sets.map((s) => s.name).join(', ')}',
  );

  final format = MemeFormat(
    sets: [for (final set in sets) set.ref],
    rerolls: int.parse(option('rerolls', '10')!),
    rounds: int.parse(option('rounds', '3')!),
    writeSeconds: int.parse(option('write', '600')!),
    voteSeconds: int.parse(option('vote', '600')!),
  );
  final engine = QuizEngineBloc(
    random: math.Random(11),
    meme: memePartyState(format, library),
  );
  final bundleFile = File(p.join('assets', 'web_client', 'bundle.zip'));
  final server = EmbeddedServer(
    engine: engine,
    serverName: 'Meme-Stream-Test',
    webClient: ZipWebClientBundle(
      loadArchive: () async => bundleFile.readAsBytes(),
    ),
    memeLibrary: () async => library,
  );
  final endpoint = await server.start(port: port);
  engine.add(SetMemeStreamingEvent(stream));
  stdout.writeln(
    'Spiel: ${endpoint.addresses.map((a) => 'http://$a:${endpoint.port}').join('  ')}'
    '  Streaming: ${stream ? 'an' : 'aus'}',
  );

  MemeState meme() => engine.state.game.meme!;
  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  Map<String, Object?> state() {
    final m = meme();
    return {
      'phase': m.phase.name,
      'round': m.round,
      'streamed': m.streamed,
      'players': [
        for (final player in engine.state.game.players.values)
          {
            'id': player.id,
            'name': player.name,
            'connected': player.isConnected,
            'template': m.assignments[player.id],
            'missing': m.missingSets[player.id] ?? const [],
            'prefetch': m.prefetchFor(player.id),
          },
      ],
      'votingIndex': m.votingIndex,
      'votingCount': m.votingOrder.length,
    };
  }

  final controlServer = await HttpServer.bind(
    InternetAddress.loopbackIPv4,
    control,
  );
  stdout.writeln('Steuerung: http://127.0.0.1:$control/state');
  await for (final request in controlServer) {
    final query = request.uri.queryParameters;
    try {
      switch (request.uri.path) {
        case '/start':
          await send(const StartMemeRoundEvent());
        case '/reroll':
          final who = query['player'] ?? 'all';
          final n = int.parse(query['n'] ?? '1');
          for (var i = 0; i < n; i++) {
            for (final id in meme().assignments.keys.toList()) {
              if (who == 'all' || who == id) await send(RerollMemeEvent(id));
            }
          }
        case '/submit':
          for (final MapEntry(key: id, value: template)
              in meme().assignments.entries.toList()) {
            await send(
              SubmitMemeEvent(
                playerId: id,
                entry: MemeEntry(
                  imageId: template,
                  texts: ['Test ${meme().round}', id],
                ),
              ),
            );
          }
        case '/close':
          await send(const CloseMemeWritingEvent());
        case '/vote':
          final author = meme().currentAuthorId;
          if (author != null) {
            for (final id in engine.state.game.players.keys) {
              if (id != author) {
                await send(
                  RateMemeEvent(
                    playerId: id,
                    votingIndex: meme().votingIndex,
                    vote: MemeVote.like,
                  ),
                );
              }
            }
          }
        case '/next':
          await send(const NextMemeEvent());
        case '/stream':
          await send(SetMemeStreamingEvent(query['on'] == '1'));
        case '/reset':
          await send(const ResetGameEvent());
        case '/state':
          break;
        default:
          request.response.statusCode = 404;
      }
      request.response
        ..headers.contentType = ContentType.json
        ..write(const JsonEncoder.withIndent('  ').convert(state()));
    } on Object catch (error) {
      request.response
        ..statusCode = 500
        ..write('$error');
    }
    await request.response.close();
  }
}
