/// The collaborator side of shared editing (#93): connects to the owner's
/// app (LAN) or its relay room, keeps unconfirmed changes and sends them
/// again after a reconnect, so a lost connection loses no input.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/models.dart';
import '../net/close_socket.dart';
import '../net/session_uri.dart';
import 'collab_ops.dart';
import 'collab_session.dart';

/// What the owner's app reports.
final class CollabRemoteState {
  const CollabRemoteState({
    required this.quiz,
    required this.revision,
    required this.locks,
    required this.participants,
  });

  /// The quiz without media bytes (previews load them from the owner).
  final Quiz quiz;
  final int revision;

  /// Question id → (client id, name) of whoever edits it.
  final Map<String, ({String id, String name})> locks;
  final List<CollabParticipant> participants;
}

enum CollabConnection { connecting, connected, reconnecting, ended, denied }

final class CollabClient {
  CollabClient({
    required this.baseUri,
    required this.token,
    required this.name,
    String? clientId,
    WebSocketChannel Function(Uri)? connect,
  }) : clientId = clientId ?? _randomId(),
       _connect = connect ?? WebSocketChannel.connect;

  final Uri baseUri;
  final String token;
  final String name;

  /// Stable for this page: a reconnect resumes the same locks.
  final String clientId;
  final WebSocketChannel Function(Uri) _connect;

  /// Base64 characters per uploaded piece (frames stay below 64 KB).
  static const chunkChars = 48000;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _retry;
  Timer? _ping;
  var _closed = false;
  String? _serverClientId;
  final _states = StreamController<CollabRemoteState>.broadcast();
  final _status = StreamController<CollabConnection>.broadcast();
  final _refusals = StreamController<String>.broadcast();
  final Map<String, JsonMap> _pending = {};
  final Map<String, Completer<String?>> _lockRequests = {};
  final Map<String, Completer<String?>> _uploads = {};
  final Set<String> _knownAssets = {};
  var _counter = 0;
  CollabRemoteState? last;
  CollabConnection status = CollabConnection.connecting;

  Stream<CollabRemoteState> get states => _states.stream;
  Stream<CollabConnection> get statuses => _status.stream;

  /// Why a change was refused (shown, never silently dropped).
  Stream<String> get refusals => _refusals.stream;

  /// Own client id as the owner knows it.
  String? get serverClientId => _serverClientId;

  static String _randomId() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 12; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  void _setStatus(CollabConnection value) {
    status = value;
    if (!_status.isClosed) _status.add(value);
  }

  Future<void> connect() async {
    _closed = false;
    _setStatus(CollabConnection.connecting);
    await _open();
  }

  Future<void> _open() async {
    if (_closed) return;
    try {
      final channel = _connect(sessionSocketUri(baseUri));
      _channel = channel;
      await channel.ready.timeout(const Duration(seconds: 8));
      _subscription = channel.stream.listen(
        (frame) => _onFrame(frame as String),
        onDone: _lost,
        onError: (Object _) => _lost(),
      );
      _send({
        'type': 'hello',
        'token': token,
        'clientId': clientId,
        'name': name,
      });
      _ping?.cancel();
      _ping = Timer.periodic(
        const Duration(seconds: 10),
        (_) => _send({'type': 'ping'}),
      );
    } on Object {
      _lost();
    }
  }

  void _lost() {
    _ping?.cancel();
    if (_closed ||
        status == CollabConnection.ended ||
        status == CollabConnection.denied) {
      return;
    }
    _setStatus(CollabConnection.reconnecting);
    for (final request in _lockRequests.values) {
      if (!request.isCompleted) request.complete('?');
    }
    _lockRequests.clear();
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 2), () => unawaited(_open()));
  }

  void _send(JsonMap message) {
    try {
      _channel?.sink.add(jsonEncode(message));
    } on Object {
      // Sent again after the reconnect.
    }
  }

  void _onFrame(String frame) {
    final json = jsonDecode(frame);
    switch (json) {
      case {'type': 'welcome', 'clientId': final String id}:
        _serverClientId = id;
        _setStatus(CollabConnection.connected);
        // Changes that were not confirmed before the connection broke.
        for (final entry in _pending.entries) {
          _send({'type': 'edit', 'opId': entry.key, 'op': entry.value});
        }
      case {'type': 'denied'}:
        _setStatus(CollabConnection.denied);
        unawaited(close());
      case {'type': 'ended'}:
        _setStatus(CollabConnection.ended);
        unawaited(close());
      case {
        'type': 'state',
        'revision': final int revision,
        'quiz': final JsonMap quiz,
        'locks': final JsonMap locks,
        'participants': final List<Object?> participants,
      }:
        final state = CollabRemoteState(
          quiz: Quiz.draftFromJson(quiz),
          revision: revision,
          locks: {
            for (final entry in locks.entries)
              if (entry.value case {
                'id': final String id,
                'name': final String name,
              })
                entry.key: (id: id, name: name),
          },
          participants: [
            for (final p in participants.whereType<JsonMap>())
              CollabParticipant.fromJson(p),
          ],
        );
        _knownAssets.addAll(_assetIds(quiz));
        last = state;
        if (!_states.isClosed) _states.add(state);
      case {'type': 'ack', 'opId': final String opId}:
        _pending.remove(opId);
        // States that arrived while own changes were under way were held
        // back (they would undo what was just typed); now the latest counts,
        // unless it is older than this answer: then the next one is on its
        // way, and this one would still undo what was just typed (#244).
        final latest = last;
        if (_pending.isEmpty &&
            latest != null &&
            latest.revision >= (json['revision'] as int? ?? 0) &&
            !_states.isClosed) {
          _states.add(latest);
        }
        if (json['refusal'] case final String refusal) {
          if (!_refusals.isClosed) _refusals.add(refusal);
        }
      case {'type': 'lockResult', 'requestId': final String requestId}:
        _lockRequests.remove(requestId)?.complete(json['holder'] as String?);
      case {'type': 'uploadDone', 'uploadId': final String uploadId}:
        _uploads.remove(uploadId)?.complete(json['assetId'] as String?);
    }
  }

  static Set<String> _assetIds(Object? value) {
    final ids = <String>{};
    void walk(Object? v) {
      if (v is List) {
        v.forEach(walk);
      } else if (v is Map<String, Object?>) {
        if (v case {'id': final String id, 'mimeType': String _}) ids.add(id);
        v.values.forEach(walk);
      }
    }

    walk(value);
    return ids;
  }

  /// Asks for the lock of [questionId]: `null` when granted, else the name
  /// of whoever edits it.
  Future<String?> lock(String questionId) {
    if (status != CollabConnection.connected) return Future.value('?');
    final id = 'l${_counter++}';
    final completer = Completer<String?>();
    _lockRequests[id] = completer;
    _send({'type': 'lock', 'questionId': questionId, 'requestId': id});
    return completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => '?',
    );
  }

  void unlock(String questionId) =>
      _send({'type': 'unlock', 'questionId': questionId});

  /// Sends [op]; media the owner does not have yet are uploaded first.
  Future<void> send(CollabOp op) async {
    var json = op.toJson();
    final uploads = <MediaAsset>[];
    void collect(Object? v) {
      if (v is List) {
        v.forEach(collect);
      } else if (v is Map<String, Object?>) {
        if (v
            case {
              'id': final String id,
              'mimeType': final String mime,
              'data': final String data,
            }
            when !_knownAssets.contains(id)) {
          uploads.add(MediaAsset(id: id, mimeType: mime, data: data));
        }
        v.values.forEach(collect);
      }
    }

    collect(json);
    for (final asset in uploads) {
      if (await _upload(asset) == null) {
        if (!_refusals.isClosed) {
          _refusals.add('Ein Medium konnte nicht übertragen werden.');
        }
        return;
      }
      _knownAssets.add(asset.id);
    }
    json = stripMediaData(json)! as JsonMap;
    final opId = '$clientId-${_counter++}';
    _pending[opId] = json;
    _send({'type': 'edit', 'opId': opId, 'op': json});
  }

  Future<String?> _upload(MediaAsset asset) async {
    final data = asset.data!;
    final id = 'u${_counter++}';
    final count = (data.length / chunkChars).ceil();
    final done = Completer<String?>();
    _uploads[id] = done;
    for (var index = 0; index < count; index++) {
      final start = index * chunkChars;
      _send({
        'type': 'upload',
        'uploadId': id,
        'index': index,
        'count': count,
        'mimeType': asset.mimeType,
        'data': data.substring(start, min(start + chunkChars, data.length)),
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return done.future.timeout(
      const Duration(minutes: 2),
      onTimeout: () => null,
    );
  }

  /// Whether changes still wait for the owner's confirmation.
  bool get hasPendingChanges => _pending.isNotEmpty;

  Future<void> close() async {
    _closed = true;
    _retry?.cancel();
    _ping?.cancel();
    await _subscription?.cancel();
    await closeSocket(_channel);
    _channel = null;
  }

  Future<void> dispose() async {
    await close();
    await _states.close();
    await _status.close();
    await _refusals.close();
  }
}
