/// Shared editing from the browser (#93): a room on the internet relay the
/// page came from, exactly like hosting a game there.
library;

import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/collab/collab_hub.dart';
import '../../core/models/models.dart';
import '../../core/net/close_socket.dart';
import '../../core/net/session_uri.dart';
import '../web_client_bundle.dart';
import 'collab_server_contract.dart';

export 'collab_server_contract.dart';

const bool collabSupported = true;

CollabTransport createCollabTransport(
  CollabHub hub, {
  WebClientBundle? webClient,
}) => CollabRelay(hub, Uri.parse(Uri.base.origin));

/// The relay room of a shared editing session.
final class CollabRelay implements CollabTransport {
  CollabRelay(this._hub, this.origin, {WebSocketChannel Function(Uri)? connect})
    : _connect = connect ?? WebSocketChannel.connect;

  final CollabHub _hub;
  final Uri origin;
  final WebSocketChannel Function(Uri) _connect;
  WebSocketChannel? _socket;
  StreamSubscription<dynamic>? _subscription;
  Timer? _heartbeat;
  final _guests = <String, StreamController<String>>{};

  void _send(JsonMap message) => _socket?.sink.add(jsonEncode(message));

  @override
  Future<List<Uri>> start() async {
    final ready = Completer<Uri>();
    final socket = _connect(
      sessionUri(origin).replace(
        scheme: origin.scheme == 'https' ? 'wss' : 'ws',
        path: '/relay/host',
      ),
    );
    _socket = socket;
    await socket.ready.timeout(const Duration(seconds: 10));
    _hub.start();
    _subscription = socket.stream.listen(
      (dynamic frame) {
        final json = jsonDecode(frame as String);
        switch (json) {
          case {'type': 'room', 'room': final String room}:
            final key = json['accessKey'];
            if (!ready.isCompleted) {
              ready.complete(
                sessionUri(origin).replace(
                  path: '/rooms/$room',
                  queryParameters: key is String
                      ? {kAccessKeyParameter: key}
                      : null,
                ),
              );
            }
          case {'type': 'open', 'id': final String id}:
            final guest = StreamController<String>();
            _guests[id] = guest;
            _hub.attach(
              stream: guest.stream,
              send: (data) => _send({'type': 'frame', 'id': id, 'data': data}),
              close: () async => _send({'type': 'close', 'id': id}),
            );
          case {
            'type': 'frame',
            'id': final String id,
            'data': final String data,
          }:
            _guests[id]?.add(data);
          case {'type': 'close', 'id': final String id}:
            unawaited(_guests.remove(id)?.close());
          case {
            'type': 'mediaRequest',
            'request': final String request,
            'asset': final String asset,
          }:
            final range = RegExp(r'^bytes=(\d+)-')
                .firstMatch(json['range'] as String? ?? '');
            final start = int.tryParse(range?.group(1) ?? '') ?? 0;
            final part = _hub.media(asset, start, mediaChunkBytes);
            _send({
              'type': 'mediaResponse',
              'request': request,
              'status': part == null ? 404 : 206,
              'headers': {
                if (part != null) ...{
                  'content-type': part.mimeType,
                  'content-length': '${part.bytes.length}',
                  'accept-ranges': 'bytes',
                  'content-range':
                      'bytes $start-${start + part.bytes.length - 1}/${part.total}',
                  'cache-control': 'no-store',
                },
              },
              'body': part == null ? '' : base64Encode(part.bytes),
            });
        }
      },
      onDone: () {
        if (!ready.isCompleted) {
          ready.completeError(StateError('Internet relay unavailable.'));
        }
      },
    );
    _heartbeat = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _send({'type': 'ping'}),
    );
    return [await ready.future.timeout(const Duration(seconds: 10))];
  }

  @override
  Future<void> stop() async {
    await _hub.end();
    // The room ends for good instead of waiting for this host to come back.
    if (_socket != null) _send({'type': 'end'});
    _heartbeat?.cancel();
    await _subscription?.cancel();
    for (final guest in _guests.values) {
      await guest.close();
    }
    _guests.clear();
    await closeSocket(_socket);
    _socket = null;
  }
}
