/// A full room says so (#121), and its size is a setting (#152): beyond
/// `RoomLimits.devices` a device gets a readable refusal instead of a
/// silently dropped connection, and players never take the places kept for
/// TVs and co-hosts.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/handlers/socket_handlers.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/room_limits.dart';
import 'package:quizmo/core/protocol/messages.dart';

/// One fake socket attached to a hub.
final class _Device {
  _Device(SocketHub hub) {
    hub.attach(
      stream: _input.stream,
      send: (frame) => received.add(ServerMessage.decode(frame)),
      close: () async => closed = true,
    );
  }

  final _input = StreamController<dynamic>();
  final received = <ServerMessage>[];
  bool closed = false;

  void send(ClientMessage message) => _input.add(message.encode());

  bool get joined => received.any((m) => m is JoinAcceptedMessage);
  bool get watching => received.any((m) => m is WatchAcceptedMessage);
  ProtocolErrorMessage? get error =>
      received.whereType<ProtocolErrorMessage>().firstOrNull;

  void dispose() => unawaited(_input.close());
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late QuizEngineBloc engine;
  late SocketHub hub;
  final devices = <_Device>[];

  _Device device() {
    final value = _Device(hub);
    devices.add(value);
    return value;
  }

  void join(_Device device, String name) => device.send(
    JoinRequest(name: name, clockOffsetMicros: 0, roundTripMicros: 1000),
  );

  setUp(() => engine = QuizEngineBloc());
  tearDown(() async {
    for (final device in devices) {
      device.dispose();
    }
    devices.clear();
    await hub.close();
    await engine.close();
  });

  test('the default room serves 128 devices', () {
    hub = SocketHub(engine: engine, serverName: 'Host');
    expect(hub.limits.devices, 128);
    expect(hub.limits, const RoomLimits());
  });

  test('the device beyond the limit learns that the room is full', () async {
    hub = SocketHub(
      engine: engine,
      serverName: 'Host',
      limits: const RoomLimits(devices: 5, reservedScreens: 0),
    );
    final inside = [for (var i = 0; i < 5; i++) device()];
    final beyond = device();
    expect(hub.connectionCount, 5);
    expect(inside.every((d) => !d.closed), isTrue);
    expect(beyond.closed, isTrue);
    expect(beyond.error!.code, 'roomFull');
    // The message names the limit in force, not a fixed number.
    expect(beyond.error!.message, contains('höchstens 5 Geräte'));
  });

  test('players never take the places kept for TVs and co-hosts', () async {
    hub = SocketHub(
      engine: engine,
      serverName: 'Host',
      limits: const RoomLimits(devices: 6, reservedScreens: 2),
    );
    final players = [for (var i = 0; i < 5; i++) device()];
    for (var i = 0; i < players.length; i++) {
      join(players[i], 'Player $i');
    }
    await _settle();
    // Four player places: the fifth player is refused although two sockets
    // of the room are still free.
    expect(players.take(4).every((d) => d.joined), isTrue);
    expect(players[4].joined, isFalse);
    expect(players[4].error!.code, 'roomFull');
    expect(players[4].closed, isTrue);
    expect(hub.connectionCount, 4);

    // The kept places go to TVs.
    final tvs = [device(), device()];
    for (final tv in tvs) {
      tv.send(const WatchRequest());
    }
    await _settle();
    expect(tvs.every((d) => d.watching), isTrue);
    expect(hub.connectionCount, 6);
  });

  test('a lobby browser counts as a player device', () async {
    hub = SocketHub(
      engine: engine,
      serverName: 'Host',
      limits: const RoomLimits(devices: 4, reservedScreens: 2),
    );
    final first = device()..send(const LobbyRequest());
    final second = device()..send(const LobbyRequest());
    final third = device()..send(const LobbyRequest());
    await _settle();
    expect(first.received.whereType<LobbySnapshotMessage>(), isNotEmpty);
    expect(second.received.whereType<LobbySnapshotMessage>(), isNotEmpty);
    expect(third.error!.code, 'roomFull');
  });

  test(
    'a returning player takes over the place of the own old socket',
    () async {
      hub = SocketHub(
        engine: engine,
        serverName: 'Host',
        limits: const RoomLimits(devices: 3, reservedScreens: 2),
      );
      final old = device();
      join(old, 'Ada');
      await _settle();
      final accepted = old.received.whereType<JoinAcceptedMessage>().single;

      // The only player place is taken by the stale socket of the same
      // player: the new socket of that player still gets in.
      final fresh = device()
        ..send(
          JoinRequest(
            name: 'Ada',
            resumePlayerId: accepted.playerId,
            resumeToken: accepted.resumeToken,
            clockOffsetMicros: 0,
            roundTripMicros: 1000,
          ),
        );
      await _settle();
      expect(fresh.joined, isTrue);
      expect(old.error!.code, 'sessionReplaced');

      // Somebody else does not.
      final other = device();
      join(other, 'Bob');
      await _settle();
      expect(other.error!.code, 'roomFull');
    },
  );

  test('the limit can change while the room is open', () async {
    hub = SocketHub(
      engine: engine,
      serverName: 'Host',
      limits: const RoomLimits(devices: 2, reservedScreens: 0),
    );
    device();
    device();
    expect(device().error!.code, 'roomFull');
    hub.limits = const RoomLimits(devices: 3, reservedScreens: 0);
    expect(device().error, isNull);
    expect(hub.connectionCount, 3);
  });
}
