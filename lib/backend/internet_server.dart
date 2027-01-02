import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/models/room_limits.dart';
import '../core/net/relay_sign_in.dart';
import '../core/net/block_protocol.dart' show kBlockUploadPath;
import 'app_sign_in_page.dart';
import 'block_files.dart' show blockNotFound;
import 'handlers/static_handlers.dart';
import 'fixed_blocks.dart';
import 'library_store.dart';
import 'room_blocks.dart';
import 'screen_rendezvous.dart';
import 'self_paced_host.dart';
import 'web_client_bundle.dart';

/// `apps`: installed apps can host here (#229).
const _appHosting = '{"service":"quizmo-relay","apps":1}';

/// Largest frame of a guest, as the hub accepts it.
const _maxGuestFrame = 64 * 1024;

/// The same frame encrypted and as base64 (#228).
const _maxSealedGuestFrame = 96 * 1024;

final class _Room {
  _Room(this.host);
  final WebSocketChannel host;
  final guests = <String, WebSocketChannel>{};
  final subscriptions = <StreamSubscription<dynamic>>[];
  DateTime created = DateTime.now();
  DateTime heartbeat = DateTime.now();

  /// The host encrypts the room (#228); a guest without its key is told so
  /// before it says anything.
  bool sealed = false;
  int nextGuest = 0;
  int nextMediaRequest = 0;
  final mediaRequests = <String, Completer<Response>>{};
}

/// What a connection counts against, per minute and address.
enum _Quota { host, guest, unlock }

/// Same-origin room relay. The dedicated host socket is the room capability:
/// guests cannot acquire it or address another guest's identity.
final class InternetServer {
  InternetServer({
    required this.publicOrigin,
    required this.webClient,
    this.maxRooms = 128,
    this.maxGuests = RoomLimits.defaultDevices,
    this.roomLifetime = const Duration(hours: 12),
    this.hostGrace = const Duration(minutes: 5),
    this.restartGrace = Duration.zero,
    this.accessKey,
    this.selfPaced,
    this.fixedBlocks = const FixedBlocks(null),
    this.library,
    this.blocks,
  });

  /// The encrypted media of the open rooms (#228); `null` switches it off.
  final RoomBlocks? blocks;

  /// Self-paced runs (#113), stored by the relay; `null` disables them.
  final SelfPacedHost? selfPaced;

  /// The fixed meme sets of this server, encrypted; the apps that have their
  /// key load them, and guests get single ones through their room.
  final FixedBlocks fixedBlocks;

  /// Lets devices and bots with a write token change those sets (#260);
  /// `null` switches it off.
  final LibraryStore? library;

  final Uri publicOrigin;
  final WebClientBundle webClient;
  final int maxRooms;

  /// Most devices per room (players, TVs and co-hosts together, #152):
  /// `QUIZMO_MAX_ROOM_DEVICES`, default 128. The host learns it with the
  /// room and never promises more places.
  final int maxGuests;

  /// Reads `QUIZMO_MAX_ROOM_DEVICES`: unset or empty is the default, anything
  /// else must be a whole number from [RoomLimits.minDevices] to
  /// [RoomLimits.maxDevices]. A typo stops the start instead of silently
  /// running with another limit.
  static int maxGuestsFrom(String? value) {
    if (value == null || value.trim().isEmpty) return RoomLimits.defaultDevices;
    return RoomLimits.parseDevices(value) ??
        (throw ArgumentError(
          'QUIZMO_MAX_ROOM_DEVICES must be a whole number from '
          '${RoomLimits.minDevices} to ${RoomLimits.maxDevices} '
          '(default ${RoomLimits.defaultDevices}).',
        ));
  }

  /// Requests around unlocking a device per minute and address: waiting,
  /// waiting again after a lost connection, sending the key.
  static const unlocksPerMinute = 120;

  /// Socket upgrades of guests per minute and address. A flood guard that
  /// must let a whole room in at once, retries included: behind a reverse
  /// proxy every guest has the proxy's address. 300 for the default room,
  /// in proportion for larger ones.
  int get guestUpgradesPerMinute => maxGuests <= RoomLimits.defaultDevices
      ? 300
      : maxGuests * 300 ~/ RoomLimits.defaultDevices;

  /// Frames per second a host may send before its room is closed (flood
  /// guard). The hub sends every guest at most one snapshot per 40 ms
  /// (`SocketHub.broadcastInterval`), so a room in full swing needs 25 per
  /// guest and second, plus chat, reactions and drafts.
  int get hostFramesPerSecond => maxGuests * 32 < 2048 ? 2048 : maxGuests * 32;
  final Duration roomLifetime;

  /// How long guests of a room whose host lost its connection are told that
  /// the room still exists. The host itself may come back later, too.
  final Duration hostGrace;

  /// How long after the start an unknown room is not reported as closed: its
  /// host may be on the way back after a restart of the relay.
  final Duration restartGrace;
  DateTime _startedAt = DateTime.now();

  /// Rooms without a host for the moment: since when, and when they opened.
  final _waiting =
      <String, ({DateTime since, DateTime created, bool sealed})>{};

  /// Access key of the reverse proxy in front of this relay (optional).
  ///
  /// The relay itself does not authenticate; it only tells the host socket
  /// the key so the host can append `?quizmo_key=` to invitation and TV links.
  /// The proxy turns that parameter into a cookie instead of asking for the
  /// Basic Auth password.
  final String? accessKey;
  final _rooms = <String, _Room>{};
  final _screens = ScreenRendezvous();

  /// New devices waiting for the key of the fixed sets; they belong to no room.
  final _devices = ScreenRendezvous(
    maxPerRoom: 128,
    maxScreens: 128,
    waitLimit: const Duration(minutes: 15),
  );
  HttpServer? _server;
  Timer? _reaper;
  int _pendingHosts = 0;
  int _httpCount = 0;
  DateTime _httpWindow = DateTime.now();
  final _upgradeWindows =
      <String, ({DateTime start, int hosts, int guests, int unlocks})>{};

  bool _allowUpgrade(Request request, _Quota quota) {
    // Deliberately ignore forwarded IP headers: accepting an untrusted one
    // would let clients bypass quotas. A proxy should enforce per-user limits.
    final peer =
        request.context['shelf.io.connection_info'] as HttpConnectionInfo?;
    final address = peer?.remoteAddress.address ?? 'unknown';
    final now = DateTime.now();
    var window = _upgradeWindows[address];
    if (window == null ||
        now.difference(window.start) >= const Duration(minutes: 1)) {
      if (_upgradeWindows.length >= 4096) {
        _upgradeWindows.removeWhere(
          (_, value) =>
              now.difference(value.start) >= const Duration(minutes: 1),
        );
        if (!_upgradeWindows.containsKey(address) &&
            _upgradeWindows.length >= 4096) {
          return false;
        }
      }
      window = (start: now, hosts: 0, guests: 0, unlocks: 0);
    }
    final full = switch (quota) {
      _Quota.host => window.hosts >= 20,
      _Quota.guest => window.guests >= guestUpgradesPerMinute,
      _Quota.unlock => window.unlocks >= unlocksPerMinute,
    };
    if (full) return false;
    _upgradeWindows[address] = (
      start: window.start,
      hosts: window.hosts + (quota == _Quota.host ? 1 : 0),
      guests: window.guests + (quota == _Quota.guest ? 1 : 0),
      unlocks: window.unlocks + (quota == _Quota.unlock ? 1 : 0),
    );
    return true;
  }

  int get roomCount => _rooms.length;

  Future<int> start({int port = 8080, String address = '127.0.0.1'}) async {
    if (!['https', 'http'].contains(publicOrigin.scheme) ||
        publicOrigin.userInfo.isNotEmpty ||
        publicOrigin.path.isNotEmpty && publicOrigin.path != '/' ||
        publicOrigin.hasQuery ||
        publicOrigin.hasFragment ||
        publicOrigin.host.isEmpty ||
        (publicOrigin.scheme == 'http' &&
            !['localhost', '127.0.0.1'].contains(publicOrigin.host))) {
      throw ArgumentError(
        'PUBLIC_ORIGIN must be an HTTPS origin (HTTP only on localhost).',
      );
    }
    if (accessKey case final key?
        when !RegExp(r'^[A-Za-z0-9_-]{32,128}$').hasMatch(key)) {
      throw ArgumentError(
        'QUIZMO_ACCESS_KEY must have 32 to 128 characters (A-Z, a-z, 0-9, _ and -).',
      );
    }
    if (await webClient.prepare() == 0 ||
        await webClient.read('index.html') == null) {
      throw StateError(
        'Missing web build. Run dart run tool/bundle_web_client.dart first.',
      );
    }
    await blocks?.open();
    await library?.open();
    final static = createWebClientHandler(webClient);
    _server = await shelf_io.serve(
      (request) async {
        final now = DateTime.now();
        if (now.difference(_httpWindow) >= const Duration(seconds: 1)) {
          _httpWindow = now;
          _httpCount = 0;
        }
        if (++_httpCount > 1000) {
          return Response(429, headers: {'retry-after': '1'});
        }
        final origin = request.headers['origin'];
        if (origin != null && origin != publicOrigin.origin) {
          return Response.forbidden('Origin rejected');
        }
        Response response;
        final path = request.url.path;
        if (path == 'api/health' && request.method == 'GET') {
          response = Response.ok(
            _appHosting,
            headers: {'content-type': 'application/json'},
          );
        } else if (path == kAppCheckPath && request.method == 'GET') {
          // The same answer, but behind the sign-in of the proxy (#229).
          response = Response.ok(
            _appHosting,
            headers: {
              'content-type': 'application/json',
              'cache-control': 'no-store',
            },
          );
        } else if (path == kAppSignInPath && request.method == 'GET') {
          response = await appSignInPage(request, publicOrigin);
        } else if (request.url.pathSegments case ['memes', ...]) {
          // Sets lay here readable before 1.11.0; never the web app instead.
          response = blockNotFound();
        } else if (request.url.pathSegments case ['blocks', ...final rest]) {
          if (request.method != 'GET' && request.method != 'HEAD') {
            return Response(405, headers: {'allow': 'GET, HEAD'});
          }
          response =
              await fixedBlocks.handle(request, rest.join('/')) ??
              blockNotFound();
        } else if (request.url.pathSegments case ['library', ...final rest]) {
          response =
              await library?.handle(request, rest.join('/')) ?? blockNotFound();
        } else if (path == 'relay/host' && request.method == 'GET') {
          if (origin != publicOrigin.origin) {
            return Response.forbidden('Origin required');
          }
          if (_rooms.length + _pendingHosts >= maxRooms) return Response(503);
          if (!_allowUpgrade(request, _Quota.host)) {
            return Response(429, headers: {'retry-after': '60'});
          }
          _pendingHosts++;
          try {
            response = await webSocketHandler(
              (channel, _) => _hostConnected(channel),
            )(request);
          } finally {
            _pendingHosts--;
          }
        } else if (path == kBlockUploadPath && request.method == 'GET') {
          final blocks = this.blocks;
          if (blocks == null) return Response.notFound('Not found');
          if (origin != publicOrigin.origin) {
            return Response.forbidden('Origin required');
          }
          if (!_allowUpgrade(request, _Quota.host)) {
            return Response(429, headers: {'retry-after': '60'});
          }
          response = await webSocketHandler(
            (WebSocketChannel channel, String? _) =>
                blocks.connected(channel, (key) {
                  // Only the host of an open room knows its key.
                  final id = _roomIdOf(key);
                  return _rooms.containsKey(id) ? id : null;
                }),
          )(request);
        } else if (request.url.pathSegments case [
          'rooms',
          final id,
          'blocks',
          final block,
        ]) {
          if (request.method != 'GET' && request.method != 'HEAD') {
            return Response(405, headers: {'allow': 'GET, HEAD'});
          }
          response =
              await fixedBlocks.handle(request, block) ??
              await blocks?.download(request, id, block) ??
              blockNotFound();
        } else if (path == 'selfpaced/publish' &&
            request.method == 'GET' &&
            selfPaced != null) {
          if (origin != publicOrigin.origin) {
            return Response.forbidden('Origin required');
          }
          if (!_allowUpgrade(request, _Quota.host)) {
            return Response(429, headers: {'retry-after': '60'});
          }
          response = await selfPaced!.publishHandler(request);
        } else if (selfPaced != null && path.startsWith('selfpaced/')) {
          response =
              await selfPaced!.handle(request) ??
              Response.notFound('Not found');
        } else if (request.url.pathSegments
            case ['rooms', final id, 'api', 'media', final asset]
            when selfPaced != null && id.startsWith('sp-')) {
          response =
              selfPaced!.media(request, id, asset) ??
              Response.notFound('Not found');
        } else if (request.url.pathSegments case ['rooms', final id, 'status']
            when request.method == 'GET') {
          final open = _rooms.containsKey(id) || _waiting.containsKey(id);
          final sealed = _rooms[id]?.sealed ?? _waiting[id]?.sealed ?? false;
          final unsure =
              !open && DateTime.now().difference(_startedAt) < restartGrace;
          response = Response(
            open
                ? 200
                : unsure
                ? 503
                : 410,
            body:
                '{"service":"quizmo-room","open":${open || unsure}'
                '${sealed ? ',"sealed":true' : ''}}',
            headers: {'content-type': 'application/json'},
          );
        } else if (request.url.pathSegments case ['rooms', final id, 'ws']
            when request.method == 'GET') {
          final room = _rooms[id];
          if (room == null) return Response.notFound('Room unavailable');
          // A full room is told to the device over its socket
          // (`_guestConnected`); a refused upgrade would look like a host
          // that cannot be reached.
          if (!_allowUpgrade(request, _Quota.guest)) {
            return Response(429, headers: {'retry-after': '60'});
          }
          response = await webSocketHandler(
            (channel, _) => _guestConnected(id, room, channel),
          )(request);
        } else if (request.url.pathSegments case [
          'rooms',
          final id,
          'screen',
          final screen,
        ]) {
          // TVs waiting for the key of an encrypted room (#228).
          if (!_rooms.containsKey(id) && !_waiting.containsKey(id)) {
            return Response.notFound('Not found');
          }
          if (!_allowUpgrade(request, _Quota.guest)) {
            return Response(429, headers: {'retry-after': '60'});
          }
          response = await _screens.handle(request, id, screen);
        } else if (request.url.pathSegments case [
          'relay',
          'unlock',
          final device,
        ]) {
          // A device that has the library key unlocks another one (#228).
          // Counted on its own: it must not use up the places of guests, who
          // all have the same address behind a proxy.
          if (!ScreenRendezvous.isAddress(device)) {
            return Response.notFound('Not found');
          }
          if (!_allowUpgrade(request, _Quota.unlock)) {
            return Response(429, headers: {'retry-after': '60'});
          }
          response = await _devices.handle(request, '', device);
        } else if (request.url.pathSegments case [
          'rooms',
          final id,
          'api',
          'media',
          final asset,
        ]) {
          response = await _media(request, id, asset);
        } else if (path.startsWith('api/') ||
            path.startsWith('relay/') ||
            path.contains('/api/') ||
            path.endsWith('/ws')) {
          response = Response.notFound('Not found');
        } else {
          response = await static(request);
        }
        return response.change(
          headers: {
            'x-content-type-options': 'nosniff',
            // Origin only, never the path: room links stay secret, while
            // OpenStreetMap tiles and the YouTube embed (both reject requests
            // without a Referer) keep working.
            'referrer-policy': 'strict-origin-when-cross-origin',
            'x-frame-options': 'DENY',
            // The camera reads the room code (#228), on this origin only.
            'permissions-policy':
                'camera=(self), microphone=(), geolocation=()',
            'cross-origin-resource-policy': 'same-origin',
            if (path == 'index.html' ||
                path.isEmpty ||
                path.startsWith('rooms/'))
              'cache-control': 'no-store',
          },
        );
      },
      address,
      port,
    );
    _startedAt = DateTime.now();
    _reaper = Timer.periodic(const Duration(seconds: 15), (_) {
      final now = DateTime.now();
      for (final entry in _rooms.entries.toList()) {
        if (now.difference(entry.value.created) > roomLifetime) {
          unawaited(_closeRoom(entry.key));
        } else if (now.difference(entry.value.heartbeat) >
            const Duration(seconds: 60)) {
          unawaited(_loseHost(entry.key));
        }
      }
      _waiting.removeWhere((id, room) {
        final over =
            now.difference(room.since) > hostGrace ||
            now.difference(room.created) > roomLifetime;
        if (over) unawaited(blocks?.closeRoom(id));
        return over;
      });
      unawaited(blocks?.sweep());
      unawaited(library?.sweep());
    });
    return _server!.port;
  }

  String _newRoomKey() => base64UrlEncode(
    List<int>.generate(32, (_) => Random.secure().nextInt(256)),
  ).replaceAll('=', '');

  /// 192 unguessable bits that do not reveal the key.
  String _roomIdOf(String key) => base64UrlEncode(
    sha256.convert(utf8.encode('quizmo-room:$key')).bytes.sublist(0, 24),
  );
  void _send(WebSocketChannel channel, Map<String, Object?> data) =>
      channel.sink.add(jsonEncode(data));

  void _hostConnected(WebSocketChannel host) {
    if (_rooms.length >= maxRooms) {
      host.sink.close(3013);
      return;
    }
    // The room id follows from its secret key: a host proves with the key
    // that the room is its own, also to a relay that was restarted and
    // remembers nothing. Guests only know the id.
    final key = _newRoomKey();
    var id = _roomIdOf(key);
    final room = _Room(host);
    _rooms[id] = room;
    void announce({String? key, bool resumed = false}) => _send(host, {
      'type': 'room',
      'room': id,
      'key': ?key,
      if (resumed) 'resumed': true,
      'maxDevices': maxGuests,
      // The relay joins spliced snapshots (#152).
      'fanout': true,
      // The relay carries encrypted rooms (#228).
      'sealed': true,
      // The relay keeps encrypted media (#228).
      if (blocks != null) 'blocks': true,
      if (accessKey != null) 'accessKey': accessKey,
    });
    announce(key: key);
    int frames = 0;
    var window = DateTime.now();
    room.subscriptions.add(
      host.stream.listen(
        (dynamic frame) {
          if (DateTime.now().difference(window) >= const Duration(seconds: 1)) {
            frames = 0;
            window = DateTime.now();
          }
          if (frame is! String ||
              frame.length > 64 * 1024 * 1024 ||
              ++frames > hostFramesPerSecond) {
            unawaited(_closeRoom(id));
            return;
          }
          try {
            final json = jsonDecode(frame);
            switch (json) {
              case {'type': 'ping'}:
                room.heartbeat = DateTime.now();
                _send(host, {'type': 'pong'});
              // The host is back: its new, still empty room becomes the old
              // one behind the same invitation.
              case {'type': 'resume', 'key': final String key}
                  when room.nextGuest == 0 && key.length <= 128:
                final resumedId = _roomIdOf(key);
                final previous = _rooms[resumedId];
                final created =
                    previous?.created ?? _waiting[resumedId]?.created;
                room.sealed =
                    previous?.sealed ?? _waiting[resumedId]?.sealed ?? false;
                if (!identical(previous, room)) {
                  // The relay may not have noticed yet that the old
                  // connection is dead.
                  unawaited(_loseHost(resumedId));
                  _rooms.remove(id);
                  id = resumedId;
                  _rooms[id] = room;
                }
                _waiting.remove(id);
                if (created != null) room.created = created;
                announce(resumed: true);
              case {'type': 'sealed'}:
                room.sealed = true;
              case {'type': 'end'}:
                unawaited(_closeRoom(id));
              case {
                'type': 'frame',
                'id': final String guest,
                'data': final String data,
              }:
                room.guests[guest]?.sink.add(data);
              // One snapshot for many guests: the shared guest game once,
              // the personal head and tail per guest (#152).
              case {
                'type': 'spliced',
                'shared': final String shared,
                'frames': final List<dynamic> frames,
              }:
                for (final frame in frames) {
                  if (frame case [
                    final String guest,
                    final String head,
                    final String tail,
                  ]) {
                    room.guests[guest]?.sink.add('$head$shared$tail');
                  }
                }
              case {'type': 'close', 'id': final String guest}:
                room.guests[guest]?.sink.close(1000);
              case {
                'type': 'mediaResponse',
                'request': final String request,
                'status': final int status,
                'headers': final Map<String, dynamic> headers,
                'body': final String body,
              }:
                final pending = room.mediaRequests[request];
                if (pending == null) break;
                if (status < 200 ||
                    status > 599 ||
                    body.length > 28 * 1024 * 1024) {
                  pending.complete(Response(502));
                  room.mediaRequests.remove(request);
                  break;
                }
                pending.complete(
                  Response(
                    status,
                    body: base64Decode(body),
                    headers: {
                      for (final name in const [
                        'content-type',
                        'content-length',
                        'content-range',
                        'accept-ranges',
                        'cache-control',
                        'content-security-policy',
                      ])
                        if (headers[name] case final String value) name: value,
                    },
                  ),
                );
                room.mediaRequests.remove(request);
              default:
                unawaited(_closeRoom(id));
            }
          } on Object {
            unawaited(_closeRoom(id));
          }
        },
        onDone: () => unawaited(_loseHost(id)),
        onError: (Object _) => unawaited(_loseHost(id)),
      ),
    );
  }

  Future<Response> _media(Request request, String id, String asset) async {
    if (request.method != 'GET' && request.method != 'HEAD') {
      return Response(405);
    }
    final room = _rooms[id];
    if (room == null || !RegExp(r'^[a-f0-9]{64}$').hasMatch(asset)) {
      return Response.notFound('Unknown room or asset');
    }
    if (room.mediaRequests.length >= 16) {
      return Response(429, headers: {'retry-after': '2'});
    }
    final key = '${room.nextMediaRequest++}';
    final pending = Completer<Response>();
    room.mediaRequests[key] = pending;
    try {
      _send(room.host, {
        'type': 'mediaRequest',
        'request': key,
        'asset': asset,
        'method': request.method,
        'access':
            request.headers['authorization']?.startsWith('Bearer ') == true
            ? request.headers['authorization']!.substring(7)
            : request.url.queryParameters['access'],
        'range': request.headers['range'],
      });
      return await pending.future.timeout(
        const Duration(seconds: 20),
        onTimeout: () =>
            Response(504, body: 'Media download timed out; retry.'),
      );
    } finally {
      room.mediaRequests.remove(key);
    }
  }

  void _guestConnected(String roomId, _Room room, WebSocketChannel channel) {
    if (_rooms[roomId] != room) {
      channel.sink.close(3013);
      return;
    }
    if (room.guests.length >= maxGuests) {
      // The same refusal as the hub's (`roomFull`), so the device shows
      // "the room is full" instead of "host unreachable" (#152).
      channel.sink.add(
        jsonEncode({
          'type': 'error',
          'code': 'roomFull',
          'message':
              'Der Raum ist voll (höchstens $maxGuests Geräte inklusive TVs). Frag die Spielleitung, ob ein Gerät den Raum verlassen kann.',
        }),
      );
      channel.sink.close(3013);
      return;
    }
    final id = '${room.nextGuest++}';
    room.guests[id] = channel;
    _send(room.host, {'type': 'open', 'id': id});
    var frames = 0;
    var window = DateTime.now();
    void disconnected() {
      if (room.guests.remove(id) != null && _rooms[roomId] == room) {
        _send(room.host, {'type': 'close', 'id': id});
      }
    }

    late final StreamSubscription<dynamic> subscription;
    subscription = channel.stream.listen(
      (dynamic frame) {
        if (DateTime.now().difference(window) >= const Duration(seconds: 1)) {
          frames = 0;
          window = DateTime.now();
        }
        final limit = room.sealed ? _maxSealedGuestFrame : _maxGuestFrame;
        if (frame is! String ||
            frame.length > limit ||
            utf8.encode(frame).length > limit ||
            ++frames > 60) {
          channel.sink.close(3008, 'Message limit');
          return;
        }
        // Never interpret guest envelopes as relay control messages.
        _send(room.host, {'type': 'frame', 'id': id, 'data': frame});
      },
      onDone: () {
        disconnected();
        room.subscriptions.remove(subscription);
      },
      onError: (Object _) {
        disconnected();
        channel.sink.close();
      },
    );
    room.subscriptions.add(subscription);
  }

  /// The host of room [id] is gone, but may come back: its guests keep
  /// trying (any code but 3001 tells them so).
  Future<void> _loseHost(String id) async {
    final room = _rooms[id];
    if (room == null) return;
    if (_waiting.length >= maxRooms) {
      final oldest = _waiting.keys.first;
      _waiting.remove(oldest);
      unawaited(blocks?.closeRoom(oldest));
    }
    _waiting[id] = (
      since: DateTime.now(),
      created: room.created,
      sealed: room.sealed,
    );
    await _closeRoom(id, code: 3015);
  }

  /// Closes room [id]; with the default [code] for good.
  Future<void> _closeRoom(String id, {int code = 3001}) async {
    final room = _rooms.remove(id);
    if (room == null) return;
    if (code == 3001) {
      _screens.closeRoom(id);
      unawaited(blocks?.closeRoom(id));
    }
    for (final pending in room.mediaRequests.values) {
      pending.complete(Response(410, body: 'Room closed'));
    }
    room.mediaRequests.clear();
    for (final subscription in room.subscriptions.toList()) {
      await subscription.cancel();
    }
    for (final guest in room.guests.values) {
      unawaited(guest.sink.close(code, 'Host disconnected'));
    }
    unawaited(room.host.sink.close(code));
  }

  Future<void> close() async {
    _reaper?.cancel();
    for (final id in _rooms.keys.toList()) {
      // A restart: hosts and guests come back by themselves.
      await _closeRoom(id, code: 3015);
    }
    _waiting.clear();
    _screens.close();
    _devices.close();
    await _server?.close(force: true);
    await blocks?.close();
    _server = null;
    _upgradeWindows.clear();
  }
}
