/// The server side of shared editing (#93), independent of the transport:
/// the LAN server and the internet relay attach their sockets here. Only the
/// owner's app runs it; the invitation token is the capability and is never
/// logged.
library;

import 'dart:async';
import 'dart:convert';

import '../models/models.dart';
import 'collab_ops.dart';
import 'collab_session.dart';

final class CollabHub {
  CollabHub({required this.session, required this.token});

  final CollabSession session;
  final String token;
  final Map<int, _CollabConnection> _connections = {};
  var _next = 0;
  StreamSubscription<void>? _states;
  Timer? _flush;
  Timer? _reaper;
  bool _ended = false;

  /// Connected collaborators (without the owner).
  int get connectionCount =>
      _connections.values.where((c) => c.clientId != null).length;

  void start() {
    _states = session.states.listen((_) => _scheduleState());
    _reaper = Timer.periodic(
      const Duration(seconds: 15),
      (_) => session.expireLocks(),
    );
  }

  void _scheduleState() {
    _flush ??= Timer(const Duration(milliseconds: 60), () {
      _flush = null;
      final state = stateMessage();
      for (final connection in _connections.values) {
        if (connection.clientId != null) connection.send(state);
      }
    });
  }

  /// The quiz as everybody sees it (without media bytes), the locks and who
  /// takes part.
  JsonMap stateMessage() => {
    'type': 'state',
    'revision': session.revision,
    'quiz': stripMediaData(session.quiz.toJson()),
    'locks': {
      for (final entry in session.locks.entries)
        entry.key: {'id': entry.value, 'name': session.nameOf(entry.value)},
    },
    'participants': [
      for (final participant in session.participants) participant.toJson(),
    ],
  };

  /// A new socket; frames arrive on [stream].
  void attach({
    required Stream<String> stream,
    required void Function(String frame) send,
    required Future<void> Function() close,
  }) {
    if (_ended) {
      send(jsonEncode({'type': 'ended'}));
      unawaited(close());
      return;
    }
    final id = _next++;
    final connection = _CollabConnection(send, close);
    _connections[id] = connection;
    connection.subscription = stream.listen(
      (frame) => _onFrame(connection, frame),
      onDone: () => _detach(id),
      onError: (Object _) => _detach(id),
    );
  }

  void _detach(int id) {
    final connection = _connections.remove(id);
    final client = connection?.clientId;
    if (client != null &&
        !_connections.values.any((other) => other.clientId == client)) {
      session.leave(client);
    }
  }

  void _onFrame(_CollabConnection connection, String frame) {
    if (frame.length > 1024 * 1024 || !connection.allowsFrame()) return;
    final Object? json;
    try {
      json = jsonDecode(frame);
    } on FormatException {
      return;
    }
    if (json is! JsonMap) return;
    final client = connection.clientId;
    switch (json) {
      case {
        'type': 'hello',
        'token': final String candidate,
        'clientId': final String clientId,
        'name': final String rawName,
      }:
        if (!_sameToken(candidate)) {
          connection.send({'type': 'denied'});
          unawaited(connection.close());
          return;
        }
        final name = cleanDisplayName(rawName);
        connection.clientId = 'c:$clientId';
        session.join(connection.clientId!, name.isEmpty ? 'Gast' : name);
        connection.send({'type': 'welcome', 'clientId': connection.clientId});
        connection.send(stateMessage());
      case _ when client == null:
        return;
      case {'type': 'ping'}:
        connection.send({'type': 'pong'});
      case {
        'type': 'lock',
        'questionId': final String questionId,
        'requestId': final String requestId,
      }:
        connection.send({
          'type': 'lockResult',
          'requestId': requestId,
          'holder': session.lock(client, questionId),
        });
      case {'type': 'unlock', 'questionId': final String questionId}:
        session.unlock(client, questionId);
      case {'type': 'edit', 'opId': final String opId, 'op': final JsonMap raw}:
        String? refusal;
        try {
          refusal = session.apply(client, opId, CollabOp.fromJson(raw));
        } on Object catch (error) {
          refusal = 'Ungültige Änderung: $error';
        }
        connection.send({
          'type': 'ack',
          'opId': opId,
          'refusal': refusal,
          // The state with this change follows a moment later: until then the
          // collaborator must not go back to an older one (#244).
          'revision': session.revision,
        });
      case {
        'type': 'upload',
        'uploadId': final String uploadId,
        'index': final int index,
        'count': final int count,
        'mimeType': final String mimeType,
        'data': final String data,
      }:
        if (count < 1 || count > 2000 || index < 0 || index >= count) return;
        final pieces = connection.uploads.putIfAbsent(
          uploadId,
          () => List<String?>.filled(count, null),
        );
        if (pieces.length != count) return;
        pieces[index] = data;
        if (pieces.any((piece) => piece == null)) return;
        connection.uploads.remove(uploadId);
        MediaAsset? asset;
        try {
          asset = session.storeUpload(base64Decode(pieces.join()), mimeType);
        } on FormatException {
          asset = null;
        }
        connection.send({
          'type': 'uploadDone',
          'uploadId': uploadId,
          'assetId': asset?.id,
        });
    }
  }

  bool _sameToken(String candidate) {
    if (candidate.length != token.length) return false;
    var difference = 0;
    for (var i = 0; i < token.length; i++) {
      difference |= token.codeUnitAt(i) ^ candidate.codeUnitAt(i);
    }
    return difference == 0;
  }

  /// Bytes of media asset [id] for the editor previews, at most [maxBytes]
  /// from [start] on.
  ({List<int> bytes, int total, String mimeType})? media(
    String id,
    int start,
    int maxBytes,
  ) {
    final asset = session.asset(id);
    final bytes = asset?.bytes;
    if (asset == null || bytes == null || start >= bytes.length) return null;
    final end = (start + maxBytes).clamp(0, bytes.length);
    return (
      bytes: bytes.sublist(start, end),
      total: bytes.length,
      mimeType: asset.mimeType,
    );
  }

  /// Ends the session: the owner stopped editing, the link no longer works.
  Future<void> end() async {
    if (_ended) return;
    _ended = true;
    _flush?.cancel();
    _reaper?.cancel();
    await _states?.cancel();
    for (final connection in _connections.values.toList()) {
      connection.send({'type': 'ended'});
      await connection.subscription?.cancel();
      await connection.close();
    }
    _connections.clear();
  }
}

final class _CollabConnection {
  _CollabConnection(this._send, this.close);

  final void Function(String) _send;
  final Future<void> Function() close;
  StreamSubscription<String>? subscription;
  String? clientId;
  final Map<String, List<String?>> uploads = {};
  var _windowStart = DateTime.now();
  var _frames = 0;

  void send(JsonMap message) => _send(jsonEncode(message));

  bool allowsFrame() {
    final now = DateTime.now();
    if (now.difference(_windowStart) >= const Duration(seconds: 1)) {
      _windowStart = now;
      _frames = 0;
    }
    return ++_frames <= 200;
  }
}
