/// Shared editing in the LAN (#93): a small server of the owner's app with
/// the web editor, the socket and the media previews.
library;

import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_web_socket/shelf_web_socket.dart';

import '../../core/collab/collab_hub.dart';
import '../../core/models/models.dart';
import '../handlers/static_handlers.dart';
import '../lan_addresses.dart';
import '../web_client_bundle.dart';
import 'collab_server_contract.dart';

export 'collab_server_contract.dart';

const bool collabSupported = true;

CollabTransport createCollabTransport(
  CollabHub hub, {
  WebClientBundle? webClient,
}) => _LanCollabServer(hub, webClient);

final class _LanCollabServer implements CollabTransport {
  _LanCollabServer(this._hub, this._webClient);

  final CollabHub _hub;
  final WebClientBundle? _webClient;
  HttpServer? _server;

  /// Next to the game port, so a game can run at the same time.
  static const preferredPort = 8090;

  @override
  Future<List<Uri>> start() async {
    final bundle = _webClient;
    final static = bundle != null && await bundle.prepare() > 0
        ? createWebClientHandler(bundle)
        : (Request _) => Response.notFound('Web editor unavailable');
    final socket = webSocketHandler(
      (channel, _) => _hub.attach(
        stream: channel.stream.cast<String>(),
        send: channel.sink.add,
        close: () async => channel.sink.close(),
      ),
    );
    FutureOr<Response> handler(Request request) {
      final segments = request.url.pathSegments;
      if (request.url.path == 'ws') return socket(request);
      if (segments case ['api', 'media', final id]) return _media(request, id);
      if (request.url.path.startsWith('api/')) {
        return Response.notFound('Not found');
      }
      return static(request);
    }

    try {
      _server = await shelf_io.serve(
        handler,
        InternetAddress.anyIPv4,
        preferredPort,
      );
    } on SocketException {
      _server = await shelf_io.serve(handler, InternetAddress.anyIPv4, 0);
    }
    _hub.start();
    final candidates = <LanAddressCandidate>[];
    try {
      for (final interface in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      )) {
        for (final address in interface.addresses) {
          candidates.add(
            LanAddressCandidate(
              address: address.address,
              interfaceName: interface.name,
            ),
          );
        }
      }
    } on Object {
      // Only the loopback address then.
    }
    final addresses = sortLanAddresses(candidates);
    return [
      for (final address in addresses.isEmpty ? ['127.0.0.1'] : addresses)
        Uri(scheme: 'http', host: address, port: _server!.port),
    ];
  }

  Response _media(Request request, String id) {
    final range = RegExp(r'^bytes=(\d+)-')
        .firstMatch(request.headers['range'] ?? '');
    final start = int.tryParse(range?.group(1) ?? '') ?? 0;
    final part = _hub.media(id, start, mediaChunkBytes);
    if (part == null) return Response.notFound('Unknown asset');
    final end = start + part.bytes.length - 1;
    return Response(
      range == null && part.bytes.length == part.total ? 200 : 206,
      body: part.bytes,
      headers: {
        'content-type': part.mimeType,
        'content-length': '${part.bytes.length}',
        'accept-ranges': 'bytes',
        'content-range': 'bytes $start-$end/${part.total}',
        'cache-control': 'no-store',
        'x-content-type-options': 'nosniff',
      },
    );
  }

  @override
  Future<void> stop() async {
    await _hub.end();
    await _server?.close(force: true);
    _server = null;
  }
}
