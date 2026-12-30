/// Many devices joining at the same moment (#152): the hub lets them in a
/// few per turn of the event loop, tells the waiting ones that the host is
/// alive, and the room hears of the stampede a few times instead of once per
/// join.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/handlers/socket_handlers.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/room_limits.dart';
import 'package:quizmo/core/protocol/messages.dart';

final class _Device {
  _Device(SocketHub hub, this.name) {
    hub.attach(
      stream: _input.stream,
      send: (frame) => received.add(ServerMessage.decode(frame)),
      close: () async => closed = true,
    );
  }

  final String name;
  final _input = StreamController<dynamic>();
  final received = <ServerMessage>[];
  bool closed = false;

  void join() => _input.add(
    JoinRequest(
      name: name,
      clockOffsetMicros: 0,
      roundTripMicros: 1000,
    ).encode(),
  );

  bool get joined => received.any((m) => m is JoinAcceptedMessage);
  List<JoinQueuedMessage> get places =>
      received.whereType<JoinQueuedMessage>().toList();
  int get snapshots => received.whereType<GameSnapshotMessage>().length;

  void leave() => unawaited(_input.close());
}

Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out.');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late QuizEngineBloc engine;
  late SocketHub hub;
  final devices = <_Device>[];
  var number = 0;
  var saveRuns = 0;

  List<_Device> gather(int count) {
    final crowd = [
      for (var i = 0; i < count; i++)
        _Device(hub, 'P${(number++).toString().padLeft(3, '0')}'),
    ];
    devices.addAll(crowd);
    return crowd;
  }

  /// A host whose storage takes [time] for every save. Like the real store:
  /// one save at a time, and everybody who asks while it runs shares the
  /// next one.
  void slowSaves(Duration time) {
    Future<void>? running;
    Future<void>? next;
    engine.persistRecovery = () {
      Future<void> run() async {
        saveRuns++;
        await Future<void>.delayed(time);
      }

      if (running == null) {
        late final Future<void> mine;
        mine = running = run().whenComplete(() {
          if (identical(running, mine)) running = null;
        });
        return mine;
      }
      return next ??= running!.then((_) {
        next = null;
        late final Future<void> mine;
        mine = running = run().whenComplete(() {
          if (identical(running, mine)) running = null;
        });
        return mine;
      });
    };
  }

  setUp(() {
    number = 0;
    saveRuns = 0;
    engine = QuizEngineBloc();
    hub = SocketHub(
      engine: engine,
      serverName: 'Host',
      limits: const RoomLimits(devices: 300, reservedScreens: 0),
    );
  });
  tearDown(() async {
    for (final device in devices) {
      device.leave();
    }
    devices.clear();
    await hub.close();
    await engine.close();
  });

  test(
    '200 simultaneous joins all get in, the waiting ones hear their place',
    () async {
      slowSaves(const Duration(milliseconds: 60));
      final crowd = gather(200);
      for (final device in crowd) {
        device.join();
      }
      await _until(() => crowd.every((d) => d.joined));

      expect(engine.state.game.players.length, 200);
      expect(crowd.where((d) => d.closed), isEmpty);
      expect(hub.waitingJoins, 0);
      // The first is let in at once and hears nothing; everybody behind was
      // told a place.
      expect(crowd.first.places, isEmpty);
      expect(crowd.skip(1).where((d) => d.places.isNotEmpty).length, 199);
      expect(crowd.last.places.first.position, 200);
      for (final device in crowd) {
        final positions = [for (final place in device.places) place.position];
        expect(positions.every((p) => p >= 1), isTrue);
        // A place only gets better.
        for (var i = 1; i < positions.length; i++) {
          expect(positions[i], lessThanOrEqualTo(positions[i - 1]));
        }
      }
    },
  );

  test('a Chris joins as Christoph, the others as typed (#129)', () async {
    final typed = [_Device(hub, 'chris'), _Device(hub, 'Christina')];
    devices.addAll(typed);
    for (final device in typed) {
      device.join();
    }
    await _until(() => typed.every((d) => d.joined));
    expect(
      engine.state.game.players.values.map((player) => player.name),
      unorderedEquals(['Christoph', 'Christina']),
    );
  });

  test('the joins of a stampede share the saves instead of waiting for one '
      'save per group', () async {
    slowSaves(const Duration(milliseconds: 400));
    final crowd = gather(150);
    for (final device in crowd) {
      device.join();
    }
    await _until(() => crowd.every((d) => d.joined));
    // One group of 32 after the other would need five saves and more.
    expect(saveRuns, lessThanOrEqualTo(4));
  });

  test(
    'once a join was answered, waiting devices hear what it takes',
    () async {
      slowSaves(const Duration(milliseconds: 60));
      final first = gather(3);
      for (final device in first) {
        device.join();
      }
      await _until(() => first.every((d) => d.joined));

      final second = gather(3);
      for (final device in second) {
        device.join();
      }
      await _until(() => second.every((d) => d.joined));
      final told = second.last.places;
      expect(told, isNotEmpty);
      expect(told.first.waitMillis, isNotNull);
      expect(told.first.waitMillis, greaterThan(0));
    },
  );

  test('a slow host keeps telling waiting devices that it is alive', () async {
    // Longer than the heartbeat of the line.
    slowSaves(SocketHub.joinLineHeartbeat + const Duration(seconds: 1));
    final crowd = gather(3);
    for (final device in crowd) {
      device.join();
    }
    await _until(() => crowd.every((d) => d.joined));
    // The place at the request and at least one sign of life afterwards.
    expect(crowd.last.places.length, greaterThanOrEqualTo(2));
    // Not taken for a socket that never asked for anything.
    expect(crowd.where((d) => d.closed), isEmpty);
  });

  test('the room hears of a stampede a few times, not of every join', () async {
    // Somebody is already in the room and watches the stampede.
    final early = gather(1).single..join();
    await _until(() => early.joined);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final before = early.snapshots;

    slowSaves(const Duration(milliseconds: 20));
    final late = gather(96);
    for (final device in late) {
      device.join();
    }
    await _until(() => late.every((d) => d.joined));
    await Future<void>.delayed(const Duration(milliseconds: 400));

    final heard = early.snapshots - before;
    expect(heard, greaterThan(0));
    expect(heard, lessThanOrEqualTo(10));
    // And the last one shows everybody.
    final last = early.received.whereType<GameSnapshotMessage>().last;
    expect(last.game.players.length, 97);
  });

  test('a room that keeps filling still gets its snapshots', () async {
    final early = gather(1).single..join();
    await _until(() => early.joined);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final before = early.snapshots;

    // Always somebody on the way in: the hold must end by itself.
    slowSaves(const Duration(milliseconds: 80));
    final late = gather(40);
    for (final device in late) {
      device.join();
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    // 1.6 s of joins without a gap.
    expect(early.snapshots - before, greaterThanOrEqualTo(3));
    await _until(() => late.every((d) => d.joined));
  });

  test('a device that leaves the line does not block it', () async {
    slowSaves(const Duration(milliseconds: 60));
    final crowd = gather(80);
    for (final device in crowd) {
      device.join();
    }
    // Gone while waiting.
    crowd[70].leave();
    await _until(
      () => [
        for (var i = 0; i < crowd.length; i++)
          if (i != 70) crowd[i],
      ].every((d) => d.joined),
    );
    await _until(() => hub.waitingJoins == 0);
    await _until(
      () =>
          engine.state.game.players.values
              .where((player) => player.isConnected)
              .length <=
          79,
    );
  });

  test('asking again while waiting keeps the place', () async {
    slowSaves(const Duration(milliseconds: 60));
    final crowd = gather(70);
    for (final device in crowd) {
      device.join();
    }
    crowd.last.join();
    await _until(() => crowd.every((d) => d.joined));
    expect(engine.state.game.players.length, 70);
    expect(crowd.last.received.whereType<ProtocolErrorMessage>(), isEmpty);
  });

  test('without the line a join is handled as it arrives', () async {
    await hub.close();
    hub = SocketHub(engine: engine, serverName: 'Host', joinLine: false);
    slowSaves(const Duration(milliseconds: 60));
    final crowd = gather(20);
    for (final device in crowd) {
      device.join();
    }
    await _until(() => crowd.every((d) => d.joined));
    expect(crowd.expand((d) => d.places), isEmpty);
  });
}
