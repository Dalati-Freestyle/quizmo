/// Where TVs wait for the key of an encrypted room, and new devices for the
/// key of the fixed meme sets (#228). The relay carries a few sealed bytes from
/// another device to them and cannot read them; it knows neither who sent them
/// nor what they are.
library;

import 'dart:async';

import 'package:shelf/shelf.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// The waiting TVs of every room.
final class ScreenRendezvous {
  /// Creates it with its limits.
  ScreenRendezvous({
    this.maxPerRoom = 16,
    this.maxScreens = 512,
    this.waitLimit = const Duration(minutes: 30),
    this.pingInterval = const Duration(seconds: 20),
  });

  /// Most TVs waiting in one room.
  final int maxPerRoom;

  /// Most TVs waiting on the whole server.
  final int maxScreens;

  /// After this the TV connects anew.
  final Duration waitLimit;

  /// Finds TVs that were switched off.
  final Duration pingInterval;

  /// More than a sealed key ever needs, as base64.
  static const maxMessage = 512;

  static final _screenId = RegExp(r'^[A-Za-z0-9_-]{22}$');

  /// Whether [id] can be the address of a waiting device.
  static bool isAddress(String id) => _screenId.hasMatch(id);
  final _waiting = <String, Map<String, WebSocketChannel>>{};

  /// Number of waiting TVs.
  int get count => _waiting.values.fold(0, (sum, room) => sum + room.length);

  static Response _unknown() => Response.notFound('Not found');

  /// Answers a request for [screen] in the open room [room]. Every unknown
  /// address gets the same answer.
  Future<Response> handle(Request request, String room, String screen) async {
    if (!isAddress(screen)) return _unknown();
    switch (request.method) {
      case 'GET':
        final here = _waiting[room];
        if (!(here?.containsKey(screen) ?? false) &&
            ((here?.length ?? 0) >= maxPerRoom || count >= maxScreens)) {
          return Response(429, headers: {'retry-after': '30'});
        }
        return webSocketHandler(
          (WebSocketChannel channel, String? _) =>
              _connected(room, screen, channel),
          pingInterval: pingInterval,
        )(request);
      case 'POST':
        final body = StringBuffer();
        var size = 0;
        await for (final part in request.read()) {
          size += part.length;
          // A little too much is read to the end, so the sender gets the
          // answer; more than that only hangs up.
          if (size > 64 * 1024) return Response(413);
          if (size <= maxMessage) body.write(String.fromCharCodes(part));
        }
        if (size > maxMessage) return Response(413);
        final text = '$body';
        if (!RegExp(r'^[A-Za-z0-9+/]+={0,2}$').hasMatch(text)) {
          return Response(400);
        }
        final channel = _waiting[room]?[screen];
        if (channel == null) return _unknown();
        channel.sink.add(text);
        return Response.ok('{}', headers: {'content-type': 'application/json'});
      default:
        return Response(405);
    }
  }

  void _connected(String room, String screen, WebSocketChannel channel) {
    final here = _waiting[room] ??= {};
    // The same TV after a lost connection.
    unawaited(here[screen]?.sink.close(1000));
    here[screen] = channel;
    final limit = Timer(waitLimit, () => channel.sink.close(1000));
    void gone() {
      limit.cancel();
      if (!identical(_waiting[room]?[screen], channel)) return;
      _waiting[room]!.remove(screen);
      if (_waiting[room]!.isEmpty) _waiting.remove(room);
    }

    channel.stream.listen(
      // A waiting TV has nothing to say.
      (_) => channel.sink.close(1008),
      onDone: gone,
      onError: (Object _) => gone(),
    );
  }

  /// Sends the TVs of a closed [room] away.
  void closeRoom(String room) {
    for (final channel in [...?_waiting.remove(room)?.values]) {
      unawaited(channel.sink.close(1000));
    }
  }

  /// Sends every TV away.
  void close() => _waiting.keys.toList().forEach(closeRoom);
}
