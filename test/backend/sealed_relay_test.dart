/// Encrypted internet rooms (#228): the relay carries the game but cannot
/// read it, nobody gets in without the key, and nothing falls back to plain
/// text. Games in the local network never use any of it.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/relay_host.dart';
import 'package:quizmo/backend/server_contract.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/core/diagnostics/diagnostic_log.dart';
import 'package:quizmo/core/diagnostics/diagnostics_collector.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/net/room_keys.dart';
import 'package:quizmo/core/net/sealed_channel.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const _origin = 'https://quiz.example.com';

/// Notes everything that passes the relay: all frames of all guests go
/// through the one connection of the host.
final class _Tap implements WebSocketChannel, WebSocketSink {
  _Tap(this._inner, this.log);

  final WebSocketChannel _inner;
  final List<String> log;

  /// Changes what the host sends.
  static String Function(String frame)? tamper;

  @override
  Stream<dynamic> get stream => _inner.stream.map((dynamic frame) {
    log.add('$frame');
    return frame;
  });
  @override
  WebSocketSink get sink => this;
  @override
  void add(dynamic data) {
    log.add('$data');
    _inner.sink.add(tamper?.call('$data') ?? data);
  }

  @override
  Future<void> close([int? closeCode, String? closeReason]) =>
      _inner.sink.close(closeCode, closeReason);
  @override
  Future<void> get ready => _inner.ready;
  @override
  int? get closeCode => _inner.closeCode;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Room {
  _Room(this.server, this.engine, this.host, this.log, this.logs);

  static Future<_Room> open({Uint8List? key, QuizEngineBloc? game}) async {
    final server = InternetServer(
      publicOrigin: Uri.parse(_origin),
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    final base = Uri.parse('http://127.0.0.1:${await server.start(port: 0)}');
    final engine =
        game ??
        QuizEngineBloc(
          questionBank: const [
            TrueFalseQuestion(
              id: 'q',
              prompt: 'Geheime Frage?',
              correctAnswer: true,
            ),
          ],
        );
    final log = <String>[];
    final diagnostics = DiagnosticsCollector(hostLog: DiagnosticLog());
    final host = RelayHost(
      engine: engine,
      origin: base,
      roomKey: key,
      diagnostics: diagnostics,
      connect: (uri) => _Tap(
        IOWebSocketChannel.connect(uri, headers: {'Origin': _origin}),
        log,
      ),
    );
    final logs = <ServerLogEntry>[];
    host.logs.listen(logs.add);
    final room = _Room(server, engine, host, log, logs);
    addTearDown(room.close);
    await host.start();
    return room;
  }

  final InternetServer server;
  final QuizEngineBloc engine;
  final RelayHost host;
  DiagnosticsCollector get diagnostics => host.diagnostics!;
  final List<String> log;
  final List<ServerLogEntry> logs;
  final clients = <QuizClient>[];

  Uri get uri => host.endpoint!.publicUri!;

  QuizClient client() {
    final client = QuizClient(baseUri: uri);
    clients.add(client);
    return client;
  }

  Future<void> close() async {
    _Tap.tamper = null;
    for (final client in clients) {
      await client.dispose();
    }
    RoomKeys.use(
      host.endpoint?.publicUri ?? Uri.parse('$_origin/rooms/x'),
      null,
    );
    await host.dispose();
    await engine.close();
    await server.close();
  }
}

/// [secret] as it could stand in a frame: plain, JSON, base64 in each of the
/// three positions, hex.
List<String> _forms(List<int> secret) => [
  utf8.decode(secret, allowMalformed: true),
  for (var skip = 0; skip < 3; skip++)
    if (secret.length > skip + 6)
      base64Encode(
        secret.sublist(skip, skip + (secret.length - skip) ~/ 3 * 3),
      ),
  secret.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(),
];

void main() {
  test('the relay carries a game it cannot read', () async {
    final key = randomBytes(32);
    final room = await _Room.open(key: key);
    RoomKeys.use(room.uri, key);
    final players = [for (var i = 0; i < 3; i++) room.client()];
    for (final (i, player) in players.indexed) {
      await player.connect(name: 'Spieler Nr. $i', handshakeProbes: 1);
    }
    final tv = room.client();
    await tv.watch();
    final started = [
      for (final client in [...players, tv])
        client.games.firstWhere(
          (game) =>
              game.round.question?.prompt == 'Geheime Frage?' &&
              game.players.length == 3,
        ),
    ];
    room.engine
      ..add(const StartGameEvent())
      ..add(const StartRoundEvent('q'));
    await Future.wait(started).timeout(const Duration(seconds: 10));
    // From a guest.
    players.first.postChat('Hallo aus dem Chat');
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(room.log.length, greaterThan(20));
    // The shared part of a snapshot still goes to the relay only once.
    expect(room.log.where((f) => f.contains('"spliced"')), isNotEmpty);
    final everything = room.log.join('\n');
    for (final secret in [
      utf8.encode('Geheime Frage?'),
      utf8.encode('Spieler Nr. 1'),
      utf8.encode('Hallo aus dem Chat'),
      utf8.encode('correctAnswer'),
      utf8.encode('resumeToken'),
      key,
    ]) {
      for (final form in _forms(secret)) {
        expect(everything.contains(form), isFalse, reason: form);
      }
    }
    expect(room.logs.join('\n'), isNot(contains(base64Encode(key))));
  });

  for (final sealed in [true, false]) {
    test('technical logs come over the server (#227), '
        '${sealed ? 'encrypted' : 'as the game does'}', () async {
      final key = sealed ? randomBytes(32) : null;
      final room = await _Room.open(key: key);
      if (key != null) RoomKeys.use(room.uri, key);
      final player = room.client();
      await player.connect(name: 'Ada', handshakeProbes: 1);
      room.diagnostics.collect();
      final log = room.diagnostics.devices.single;
      for (var i = 0; i < 200 && log.asked; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(log.status, DiagnosticDeviceStatus.complete);
      expect(log.logs.values.single.entries, isNotEmpty);
      expect(
        room.log.any((frame) => frame.contains('diagnosticsChunk')),
        !sealed,
      );
    });
  }

  test('without the key a guest is told so before it says its name', () async {
    final room = await _Room.open(key: randomBytes(32));
    await expectLater(
      room.client().connect(name: 'Neugierig', handshakeProbes: 1),
      throwsA(
        isA<JoinRejectedException>().having(
          (e) => e.code,
          'code',
          kRoomCodeNeeded,
        ),
      ),
    );
    expect(room.log.join(), isNot(contains('Neugierig')));
  });

  test('an older app is refused by the host', () async {
    final room = await _Room.open(key: randomBytes(32));
    final socket = IOWebSocketChannel.connect(
      room.uri.replace(scheme: 'ws', path: '${room.uri.path}/ws'),
    );
    socket.sink.add('{"type":"joinRequest","name":"Alt"}');
    final frames = await socket.stream.toList().timeout(
      const Duration(seconds: 5),
    );
    expect(frames.single, contains(kRoomCodeNeeded));
    expect(room.engine.state.game.players, isEmpty);
  });

  test('a wrong key is refused, not retried', () async {
    final room = await _Room.open(key: randomBytes(32));
    RoomKeys.use(room.uri, randomBytes(32));
    final client = room.client();
    await expectLater(
      client.connect(name: 'Falsch', handshakeProbes: 1),
      throwsA(
        isA<JoinRejectedException>().having(
          (e) => e.code,
          'code',
          kRoomCodeWrong,
        ),
      ),
    );
    expect(client.joinAttempts, 1);
    expect(room.engine.state.game.players, isEmpty);
  });

  test('a device with a key never talks to an unencrypted room', () async {
    final room = await _Room.open();
    RoomKeys.use(room.uri, randomBytes(32));
    await expectLater(
      room.client().connect(
        name: 'Vorsichtig',
        handshakeProbes: 1,
        joinAttempts: 1,
      ),
      throwsA(anything),
    );
    expect(room.log.join(), isNot(contains('Vorsichtig')));
  });

  // Snapshots travel in parts: the guest's own and the one all guests share.
  for (final part in ['own', 'shared']) {
    test('a changed snapshot ($part part) is never shown', () async {
      final key = randomBytes(32);
      final room = await _Room.open(key: key);
      RoomKeys.use(room.uri, key);
      final client = room.client();
      await client.connect(name: 'Anna', handshakeProbes: 1);
      // A snapshot is only split when there is more than one guest.
      await room.client().connect(name: 'Ben', handshakeProbes: 1);
      // What belongs to joining is still on its way.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final closed = client.statuses.firstWhere(
        (status) => status == QuizClientStatus.disconnected,
      );
      final seen = <GameState>[];
      client.games.listen(seen.add);
      var changed = 0;
      String flip(String data) =>
          '${data.substring(0, 40)}${data[40] == 'A' ? 'B' : 'A'}'
          '${data.substring(41)}';
      _Tap.tamper = (frame) {
        final json = jsonDecode(frame) as Map<String, dynamic>;
        if (json['type'] != 'spliced') return frame;
        changed++;
        return jsonEncode({
          ...json,
          if (part == 'shared') 'shared': flip(json['shared'] as String),
          if (part == 'own')
            'frames': [
              for (final [id, head, tail] in json['frames'] as List<dynamic>)
                [id, flip(head as String), tail],
            ],
        });
      };
      room.engine.add(const StartGameEvent());
      await closed.timeout(const Duration(seconds: 5));
      expect(changed, greaterThan(0));
      expect(seen, isEmpty);
    });
  }

  test('a room without a key stays as it was', () async {
    final room = await _Room.open();
    final status = await http.get(Uri.parse('${room.uri}/status'));
    expect(status.body, isNot(contains('sealed')));
    await room.client().connect(name: 'Offen', handshakeProbes: 1);
    expect(room.log.join(), contains('Offen'));
  });

  test('local addresses never have a key', () {
    final lan = Uri.parse('http://192.168.1.42:8080');
    expect(RoomKeys.of(lan), isNull);
    expect(() => RoomKeys.use(lan, randomBytes(32)), throwsArgumentError);
  });
}
