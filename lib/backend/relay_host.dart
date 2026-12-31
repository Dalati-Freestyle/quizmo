import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:shelf/shelf.dart';

import '../core/diagnostics/diagnostics_collector.dart';
import '../core/engine/quiz_engine_bloc.dart';
import '../core/models/media_attachment.dart';
import '../core/models/meme.dart' show MemeLibrary;
import '../core/models/room_limits.dart';
import '../core/net/block_protocol.dart';
import '../core/net/block_uploader.dart';
import '../core/net/close_socket.dart';
import '../core/net/meme_server_store.dart' show MemeServerStore;
import '../core/net/retry_backoff.dart';
import '../core/net/room_keys.dart';
import '../core/net/sealed_channel.dart';
import '../core/net/sealed_media.dart';
import '../core/net/session_uri.dart';
import '../core/protocol/messages.dart' show ProtocolErrorMessage, SplicedFrame;
import 'handlers/socket_handlers.dart';
import 'handlers/media_handlers.dart';
import 'meme_blocks.dart';
import 'server_contract.dart';

/// How far the pictures of a Meme-Party are on their way to the server
/// (#228), and what the host should know about it.
final class MemeUploadState {
  /// Creates the state.
  const MemeUploadState({
    this.waiting = 0,
    this.stopped,
    this.skipped = const [],
  });

  /// Pictures that are still on their way.
  final int waiting;

  /// Why the server takes no more pictures; from then on only devices with
  /// the sets play.
  final BlockRefusal? stopped;

  /// Templates that were too large for the server.
  final List<String> skipped;
}

/// Publishes the engine of a browser or an installed app (#229) through an
/// internet relay.
/// Only SocketHub's redacted player messages leave the host.
final class RelayHost implements EmbeddedQuizServer {
  RelayHost({
    required QuizEngineBloc engine,
    required this.origin,
    this.serverName = 'Quizmo Host',
    WebSocketChannel Function(Uri)? connect,
    this.onReconnectFailed,
    this.roomKey,
    Future<MemeLibrary> Function()? memeLibrary,
    Future<MemeServerStore?> Function()? fixedMemeSets,
    RoomLimits limits = const RoomLimits(),
    RetryBackoff? backoff,
    this.heartbeatInterval = const Duration(seconds: 15),
    this.playersReturnTime = const Duration(seconds: 20),
    this.diagnostics,
  }) : _engine = engine,
       _backoff = backoff ?? RetryBackoff(),
       _connect = connect ?? WebSocketChannel.connect,
       _memeLibrary = memeLibrary,
       _fixedMemeSets = fixedMemeSets,
       _limits = limits;

  /// Collects the technical logs of the devices (#227).
  final DiagnosticsCollector? diagnostics;

  /// The host's meme library: the pictures of an encrypted room come from
  /// it (#228).
  final Future<MemeLibrary> Function()? _memeLibrary;

  /// The host's access to the fixed sets of its server (#228).
  final Future<MemeServerStore?> Function()? _fixedMemeSets;
  MemeBlocks? _memes;
  bool _relayHasBlocks = false;
  MemeUploadState _memeUpload = const MemeUploadState();
  final _memeUploads = StreamController<MemeUploadState>.broadcast();
  late final SealedMediaAnswers? _mediaAnswers = switch (roomKey) {
    final key? => SealedMediaAnswers(key),
    null => null,
  };

  /// Whether devices without the sets can play: the room is encrypted and
  /// the server keeps its pictures.
  bool get carriesMemePictures =>
      _memes != null && _relayHasBlocks && _memeUpload.stopped == null;

  /// See [MemeUploadState].
  Stream<MemeUploadState> get memeUploads => _memeUploads.stream;

  void _memeUploadChanged(MemeUploadState state) {
    _memeUpload = state;
    if (!_memeUploads.isClosed) _memeUploads.add(state);
  }

  MemeBlocks? _createMemeBlocks() {
    final library = _memeLibrary;
    if (roomKey == null || library == null) return null;
    return MemeBlocks(
      library: library,
      fixedSets: _fixedMemeSets,
      server: origin,
      uploader: BlockUploader(
        connect: () => _connect(
          sessionUri(origin).replace(
            scheme: origin.scheme == 'https' ? 'wss' : 'ws',
            path: '/$kBlockUploadPath',
          ),
        ),
        // Only while the host is in its room.
        roomKey: () => _reconnecting ? null : _roomKey,
        onProgress: (progress) => _memeUploadChanged(
          MemeUploadState(
            waiting: progress.waiting,
            stopped: _memeUpload.stopped,
            skipped: _memeUpload.skipped,
          ),
        ),
      ),
      onSkipped: (name) => _memeUploadChanged(
        MemeUploadState(
          waiting: _memeUpload.waiting,
          stopped: _memeUpload.stopped,
          skipped: [..._memeUpload.skipped, name],
        ),
      ),
      onUnavailable: (reason) {
        _memeUploadChanged(
          MemeUploadState(stopped: reason, skipped: _memeUpload.skipped),
        );
        _log(
          ServerLogLevel.warning,
          'The server takes no more meme pictures (${reason.name}). '
          'Devices without the sets need them from now on.',
        );
        if (!_engine.isClosed && _engine.state.game.meme != null) {
          _engine.add(const SetMemeStreamingEvent(false));
        }
      },
    );
  }

  /// What the host asked for; the relay may allow less ([relayDevices]).
  RoomLimits _limits;

  /// Most devices per room on this relay (`QUIZMO_MAX_ROOM_DEVICES`), told
  /// with the room; `null` before the room is open and on older relays,
  /// which serve 128.
  int? relayDevices;

  RoomLimits get _effectiveLimits =>
      _limits.within(relayDevices ?? RoomLimits.defaultDevices);

  @override
  RoomLimits get limits => _effectiveLimits;

  @override
  set limits(RoomLimits value) {
    _limits = value;
    _hub?.limits = _effectiveLimits;
  }

  final WebSocketChannel Function(Uri) _connect;

  /// Runs after every failed attempt to come back, before the next one: an
  /// app finds out here that its sign-in is over (#229).
  final Future<void> Function()? onReconnectFailed;

  /// The key of the room (#228): with it every connection of a guest is
  /// encrypted, without one the relay carries plain text as before. Never
  /// logged and never sent to the relay.
  final Uint8List? roomKey;

  final Uri origin;
  String serverName;
  QuizEngineBloc _engine;
  final _logs = StreamController<ServerLogEntry>.broadcast();
  final _guests = <String, StreamController<String>>{};
  WebSocketChannel? _socket;
  StreamSubscription<dynamic>? _subscription;
  SocketHub? _hub;
  Timer? _heartbeat;
  ServerEndpoint? _endpoint;
  String? _accessKey;

  /// Secret of the room: whoever holds it hosts the room behind the
  /// invitation. Never shown, logged or sent to a guest.
  String? _roomKey;

  /// Id of the room.
  String? _room;

  bool _reconnecting = false;
  Timer? _reconnectTimer;
  bool _pongMissing = false;

  /// Whether the game goes on by itself after the reconnect, and whom it
  /// waits for.
  bool _resumesGame = false;
  Set<String> _awaitedPlayers = const {};
  Timer? _returnTimer;
  StreamSubscription<void>? _returnSubscription;

  final RetryBackoff _backoff;

  /// How often the host tells the relay that it is there.
  final Duration heartbeatInterval;

  /// How long a reconnected host waits for the players before the game goes
  /// on.
  final Duration playersReturnTime;

  @override
  bool get isRunning => _endpoint != null;
  @override
  bool get isReconnecting => _reconnecting;
  @override
  ServerEndpoint? get endpoint => _endpoint;
  @override
  int get connectionCount => _hub?.connectionCount ?? 0;

  @override
  List<ConnectionHealth> get connectionHealth =>
      _hub?.connectionHealth ?? const [];

  @override
  DeviceCheckStatus? get deviceCheck => _hub?.deviceCheck;

  @override
  DeviceCheckStatus? startDeviceCheck() => _hub?.startDeviceCheck();

  @override
  void stopDeviceCheck() => _hub?.stopDeviceCheck();
  @override
  bool get servesWebClient => isRunning;
  @override
  Stream<ServerLogEntry> get logs => _logs.stream;

  void _send(Map<String, Object?> message) {
    _flushSpliced();
    _socket?.sink.add(jsonEncode(message));
  }

  /// Encrypts what a broadcast sends to every guest, once.
  final _sharedSeal = SharedSeal();

  /// Attaches the guest [id] of an encrypted room. The hub hears of it only
  /// after the handshake, so without the key nobody reaches the game.
  void _attachSealed(
    String id,
    Stream<String> frames,
    List<int> key,
    bool Function() isCurrent,
  ) {
    final clear = StreamController<String>();
    SealedHostEnd? end;
    var refused = false;
    void send(String data) {
      if (isCurrent()) _send({'type': 'frame', 'id': id, 'data': data});
    }

    void close() {
      if (isCurrent()) _send({'type': 'close', 'id': id});
    }

    void refuse(String code, String message) {
      if (refused) return;
      refused = true;
      // In the clear: this guest cannot read anything else.
      send(ProtocolErrorMessage(code: code, message: message).encode());
      close();
    }

    final timeout = Timer(const Duration(seconds: 15), () {
      if (end == null) close();
    });
    Future<void> handshake(String frame) async {
      if (!SealedHostEnd.isHandshake(frame)) {
        refuse(
          kRoomCodeNeeded,
          'Dieser Raum ist verschlüsselt. Aktualisiere Quizmo und füge den Raum-Code ein.',
        );
        return;
      }
      try {
        final (accepted, answer) = await SealedHostEnd.accept(
          frame,
          roomKey: key,
          prologue: roomPrologue(origin, _room!),
          shared: _sharedSeal,
        );
        if (!isCurrent()) return;
        end = accepted;
        send(answer);
        _hub!.attach(
          stream: clear.stream,
          send: (data) => accepted.send(data, send),
          sendSpliced: (frame) => accepted.sendSpliced(frame, (sealed) {
            if (isCurrent()) _sendSpliced(id, sealed);
          }),
          close: () => accepted.afterSending(close),
        );
      } on Exception {
        refuse(kRoomCodeWrong, roomCodeMessages[kRoomCodeWrong]!);
      }
    }

    Future<void>? starting;
    frames.listen(
      (frame) async {
        if (refused) return;
        if (starting == null) {
          await (starting = handshake(frame));
          return;
        }
        // A guest speaks only after the answer; anything earlier is not
        // from a real one and waits like everything else.
        await starting;
        end?.receive(frame, clear.add, () {
          _log(
            ServerLogLevel.warning,
            'A guest was disconnected: its encrypted message was damaged.',
          );
          close();
        });
      },
      onDone: () {
        timeout.cancel();
        // Frames still being opened come first.
        if (end case final end?) {
          end.afterReceiving(clear.close);
        } else {
          clear.close();
        }
      },
    );
  }

  /// Whether the relay joins spliced frames itself (#152); relays before
  /// 1.9.0 only forward whole frames.
  bool _relayFansOut = false;

  /// Snapshots of the current turn of the event loop, grouped by their
  /// shared part: one broadcast sends the guest game once instead of once
  /// per guest through the host's single connection (#152).
  final _spliced = <String, List<List<String>>>{};
  bool _flushScheduled = false;

  void _sendSpliced(String id, SplicedFrame frame) {
    if (!_relayFansOut) {
      _send({'type': 'frame', 'id': id, 'data': frame.joined});
      return;
    }
    (_spliced[frame.shared] ??= []).add([id, frame.head, frame.tail]);
    if (_flushScheduled) return;
    _flushScheduled = true;
    scheduleMicrotask(_flushSpliced);
  }

  /// Sends the grouped snapshots; called before any other frame so that
  /// every guest keeps the order of its frames.
  void _flushSpliced() {
    _flushScheduled = false;
    if (_spliced.isEmpty) return;
    final batches = [..._spliced.entries];
    _spliced.clear();
    for (final MapEntry(key: shared, value: frames) in batches) {
      _socket?.sink.add(
        frames.length == 1
            ? jsonEncode({
                'type': 'frame',
                'id': frames.single[0],
                'data': '${frames.single[1]}$shared${frames.single[2]}',
              })
            : jsonEncode({
                'type': 'spliced',
                'shared': shared,
                'frames': frames,
              }),
      );
    }
  }

  @override
  Future<ServerEndpoint> start({int port = 8080}) async {
    if (isRunning) return _endpoint!;
    if (origin.scheme != 'https' &&
        origin.host != 'localhost' &&
        origin.host != '127.0.0.1') {
      throw StateError(
        'Internet hosting requires HTTPS. Configure TLS for your domain.',
      );
    }
    try {
      _memeUpload = const MemeUploadState();
      _memes = _createMemeBlocks();
      _hub = SocketHub(
        engine: _engine,
        mediaGrants: _memes,
        serverName: serverName,
        limits: _effectiveLimits,
        diagnostics: diagnostics,
        onLog: (entry) {
          if (!_logs.isClosed) _logs.add(entry);
        },
      );
      final room = await _openRoom();
      _endpoint = ServerEndpoint(
        port: origin.port,
        addresses: [origin.host],
        // Invitation, TV link and their QR codes carry the proxy access key,
        // so guests skip the Basic Auth prompt.
        publicUri: sessionUri(origin).replace(
          path: '/rooms/$room',
          queryParameters: _accessKey == null && roomKey == null
              ? null
              : {
                  kAccessKeyParameter: ?_accessKey,
                  if (roomKey != null) kSealedParameter: '1',
                },
        ),
        recoverySessionId: _engine.recoverySessionId,
      );
      return _endpoint!;
    } on Object {
      await stop();
      rethrow;
    }
  }

  /// Connects to the relay and returns the id of the room: a new one, or
  /// with [_roomKey] the room this host had before its connection was lost.
  Future<String> _openRoom() async {
    final resumeKey = _roomKey;
    final ready = Completer<String>();
    // A failure before anybody waits for it is no unhandled error.
    ready.future.ignore();
    final socket = _connect(
      sessionUri(origin).replace(
        scheme: origin.scheme == 'https' ? 'wss' : 'ws',
        path: '/relay/host',
      ),
    );
    _socket = socket;
    await socket.ready.timeout(const Duration(seconds: 10));
    if (!identical(_socket, socket)) {
      unawaited(closeSocket(socket));
      throw StateError('Internet relay unavailable.');
    }
    _subscription = socket.stream.listen(
      (dynamic frame) {
        if (!identical(_socket, socket)) return;
        try {
          final json = jsonDecode(frame as String);
          switch (json) {
            case {'type': 'room', 'room': final String room}:
              if (json['accessKey'] case final String key) _accessKey = key;
              _relayFansOut = json['fanout'] == true;
              _relayHasBlocks = json['blocks'] == true;
              // The relay's own limit (#152): never promise more places
              // than it serves, so a device beyond hears "room full" from
              // the hub instead of a refused connection.
              if (json['maxDevices'] case final int devices
                  when devices >= RoomLimits.minDevices) {
                relayDevices = devices;
                _hub?.limits = _effectiveLimits;
              }
              if (resumeKey != null && json['resumed'] != true) {
                // The relay opens a new room first; the key turns it into
                // the old one, so every link and QR code stays valid.
                _send({'type': 'resume', 'key': resumeKey});
                return;
              }
              if (json['key'] case final String key) _roomKey = key;
              _room = room;
              if (roomKey != null) {
                if (json['sealed'] != true) {
                  // Never fall back to a room the server can read.
                  if (!ready.isCompleted) {
                    ready.completeError(
                      StateError('This server cannot carry encrypted rooms.'),
                    );
                  }
                  return;
                }
                _send({'type': 'sealed'});
              }
              if (!ready.isCompleted) ready.complete(room);
            case {'type': 'pong'}:
              _pongMissing = false;
            case {'type': 'open', 'id': final String id}:
              final guest = StreamController<String>();
              _guests[id] = guest;
              // After a reconnect the relay counts its guests from the start:
              // a late frame for a guest of the old connection must never
              // reach the new one with the same number.
              bool isCurrent() => identical(_guests[id], guest);
              if (roomKey case final key?) {
                _attachSealed(id, guest.stream, key, isCurrent);
                return;
              }
              _hub!.attach(
                stream: guest.stream,
                send: (data) {
                  if (isCurrent()) {
                    _send({'type': 'frame', 'id': id, 'data': data});
                  }
                },
                sendSpliced: (frame) {
                  if (isCurrent()) _sendSpliced(id, frame);
                },
                close: () async {
                  if (isCurrent()) _send({'type': 'close', 'id': id});
                },
              );
            case {
              'type': 'frame',
              'id': final String id,
              'data': final String data,
            }:
              _guests[id]?.add(data);
            case {'type': 'close', 'id': final String id}:
              _guests.remove(id)?.close();
            case {
              'type': 'mediaRequest',
              'request': final String request,
              'asset': final String asset,
              'method': final String method,
              'access': final String? access,
              'range': final String? range,
            }:
              unawaited(
                _serveMedia(socket, request, asset, method, access, range),
              );
          }
        } on Object {
          socket.sink.close(3002, 'Invalid relay message');
        }
      },
      onDone: () {
        if (!ready.isCompleted) {
          ready.completeError(StateError('Internet relay unavailable.'));
        } else {
          _connectionLost(socket, closeCode: socket.closeCode);
        }
      },
      onError: (Object error) {
        if (!ready.isCompleted) {
          ready.completeError(StateError('Internet relay unavailable.'));
        }
      },
    );
    final room = await ready.future.timeout(const Duration(seconds: 10));
    _pongMissing = false;
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(heartbeatInterval, (_) {
      // A network that vanished closes no socket: an unanswered ping tells
      // it long before the browser does.
      if (_pongMissing) {
        _connectionLost(socket);
        return;
      }
      _pongMissing = true;
      _send({'type': 'ping'});
    });
    return room;
  }

  /// The connection to the relay is gone. The game pauses and the host comes
  /// back into the same room on its own, unless the relay closed it for good.
  void _connectionLost(WebSocketChannel socket, {int? closeCode}) {
    if (!identical(_socket, socket) || _endpoint == null) return;
    _dropConnection();
    _cancelAutoResume();
    final game = _engine.state.game;
    if (!game.recoveryPaused) {
      _resumesGame = true;
      _awaitedPlayers = {for (final player in game.connectedPlayers) player.id};
    }
    if (!_engine.isClosed) _engine.add(const PauseForRecoveryEvent());
    for (final guest in _guests.values) {
      guest.close();
    }
    _guests.clear();
    if (_roomKey == null || closeCode == 3001 || closeCode == 3002) {
      _endpoint = null;
      _resumesGame = false;
      _log(
        ServerLogLevel.error,
        'Internet connection lost. Restart hosting and share the new room link.',
      );
      return;
    }
    _reconnecting = true;
    _log(
      ServerLogLevel.warning,
      'Internet connection lost. Reconnecting to the same room…',
    );
    _scheduleReconnect(1);
  }

  void _scheduleReconnect(int attempt) {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(_backoff.delayFor(attempt), () async {
      try {
        await _openRoom();
      } on Object {
        // Still offline, or the relay restarts: the room waits.
        if (!_reconnecting) return;
        _dropConnection();
        try {
          await onReconnectFailed?.call();
        } on Object {
          // Only a hint for the host; the next attempt comes anyway.
        }
        if (_reconnecting) _scheduleReconnect(attempt + 1);
        return;
      }
      _reconnecting = false;
      _memes?.uploader.resume();
      _log(
        ServerLogLevel.info,
        'Internet connection restored. The invitation stays the same.',
      );
      _resumeGameWithPlayers();
    });
  }

  /// Lets go of the socket without waiting for a goodbye nobody answers.
  void _dropConnection() {
    _heartbeat?.cancel();
    _heartbeat = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
    unawaited(closeSocket(_socket));
    _socket = null;
    _spliced.clear();
  }

  /// Goes on with the saved time once everybody who was there is back, at
  /// the latest after [playersReturnTime]. A host who decides earlier wins,
  /// and a game that was paused before stays paused.
  void _resumeGameWithPlayers() {
    if (!_resumesGame) return;
    final engine = _engine;
    void resume() {
      _cancelAutoResume();
      _resumesGame = false;
      if (!engine.isClosed) {
        engine.add(
          const ResumeRecoveredGameEvent(RecoveryTimerPolicy.savedTime),
        );
      }
    }

    bool everybodyBack() => _awaitedPlayers.every(
      (id) => engine.state.game.players[id]?.isConnected ?? true,
    );
    _returnTimer = Timer(playersReturnTime, resume);
    _returnSubscription = engine.stream.listen((_) {
      if (everybodyBack()) resume();
    });
    if (_awaitedPlayers.isEmpty) resume();
  }

  void _cancelAutoResume() {
    _returnTimer?.cancel();
    _returnTimer = null;
    unawaited(_returnSubscription?.cancel());
    _returnSubscription = null;
  }

  void _log(ServerLogLevel level, String message) {
    if (_logs.isClosed) return;
    _logs.add(
      ServerLogEntry(
        level: level,
        message: message,
        atMicros: DateTime.now().microsecondsSinceEpoch,
      ),
    );
  }

  Future<void> _serveMedia(
    WebSocketChannel socket,
    String request,
    String asset,
    String method,
    String? access,
    String? range,
  ) async {
    // An answer for a connection that is gone must not reach a request of
    // the next one with the same number.
    void answer(Map<String, Object?> message) {
      if (identical(_socket, socket)) _send(message);
    }

    try {
      if (roomKey case final key?) {
        answer(await _sealedMediaAnswer(key, request, asset, method, access));
        return;
      }
      final response = serveMedia(
        Request(
          method,
          Uri(
            scheme: 'https',
            host: 'relay.invalid',
            path: '/api/media/$asset',
            queryParameters: {'access': ?access},
          ),
          headers: {'range': ?range},
        ),
        asset,
        _engine,
        maxBodyBytes: mediaChunkBytes,
      );
      final body = BytesBuilder(copy: false);
      await response.read().forEach(body.add);
      answer({
        'type': 'mediaResponse',
        'request': request,
        'status': response.statusCode,
        'headers': response.headers,
        'body': base64Encode(body.takeBytes()),
      });
    } on Object {
      answer({
        'type': 'mediaResponse',
        'request': request,
        'status': 502,
        'headers': <String, String>{},
        'body': '',
      });
      _log(
        ServerLogLevel.error,
        'Media transfer failed. The guest can retry the download.',
      );
    }
  }

  /// The answer to an encrypted request: [nonce] stands where the medium
  /// would, [sealed] is the request itself. Whoever has no key learns nothing.
  Future<Map<String, Object?>> _sealedMediaAnswer(
    Uint8List key,
    String request,
    String nonce,
    String method,
    String? sealed,
  ) async {
    final query = method == 'GET'
        ? await openMediaRequest(key, nonce, sealed)
        : null;
    if (query == null) {
      return {
        'type': 'mediaResponse',
        'request': request,
        'status': 404,
        'headers': <String, String>{},
        'body': '',
      };
    }
    final access = _engine.access;
    final credential = query.who == null
        ? null
        : access.credentialDigests
              .where((digest) => mediaCredentialName(digest) == query.who)
              .firstOrNull;
    final response = serveMedia(
      Request(
        'GET',
        Uri.parse('https://relay.invalid/api/media/${query.asset}'),
        headers: {'range': 'bytes=${query.start}-${query.end}'},
      ),
      query.asset,
      _engine,
      maxBodyBytes: sealedMediaChunkBytes,
      admitted: credential != null || !access.requiresCredential,
    );
    final body = BytesBuilder(copy: false);
    await response.read().forEach(body.add);
    final answer = await _mediaAnswers!.seal(
      nonce: nonce,
      credential: credential,
      asset: query.asset,
      status: response.statusCode,
      contentRange: response.headers['content-range'],
      bytes: response.statusCode == 206 ? body.takeBytes() : null,
    );
    return {
      'type': 'mediaResponse',
      'request': request,
      'status': 200,
      'headers': {
        'content-type': 'application/octet-stream',
        'content-length': '${answer.length}',
        'cache-control': 'no-store',
      },
      'body': base64Encode(answer),
    };
  }

  @override
  Future<void> replaceEngine(
    QuizEngineBloc engine, {
    String? serverName,
  }) async {
    _engine = engine;
    if (serverName != null) this.serverName = serverName;
    await _hub?.replaceEngine(engine, serverName: serverName);
  }

  @override
  Future<void> stop() async {
    _reconnecting = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _cancelAutoResume();
    _resumesGame = false;
    // Ends the room for good; without it the relay would keep it waiting for
    // this host.
    if (_endpoint != null) _send({'type': 'end'});
    _roomKey = null;
    _memes?.close();
    _memes = null;
    _heartbeat?.cancel();
    _heartbeat = null;
    await _subscription?.cancel();
    _subscription = null;
    await _hub?.close();
    _hub = null;
    for (final guest in _guests.values) {
      await guest.close();
    }
    _guests.clear();
    await closeSocket(_socket);
    _socket = null;
    _endpoint = null;
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _logs.close();
    await _memeUploads.close();
  }
}
