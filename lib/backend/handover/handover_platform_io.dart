import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

import '../../core/data/background.dart';
import '../../core/handover/handover_client.dart';
import '../../core/handover/handover_session.dart';
import '../handlers/static_handlers.dart';
import '../lan_addresses.dart';
import '../web_client_bundle.dart';
import 'handover_handler.dart';

/// The apps can send.
const bool handoverSupported = true;

/// The name this device suggests for itself.
String handoverDeviceName() {
  if (Platform.isAndroid) return 'Android';
  if (Platform.isIOS) return 'iPhone';
  return Platform.localHostname;
}

/// Writes the incoming file into a temporary folder.
Future<HandoverSink> createHandoverSink() async =>
    _FileSink(await Directory.systemTemp.createTemp('quizmo-handover'));

final class _FileSink implements HandoverSink {
  _FileSink(this._folder) : _file = File('${_folder.path}/incoming') {
    _out = _file.openSync(mode: FileMode.write);
  }

  final Directory _folder;
  final File _file;
  late final RandomAccessFile _out;
  var _open = true;

  @override
  Future<void> add(Uint8List piece) => _out.writeFrom(piece);

  Future<void> _close() async {
    if (!_open) return;
    _open = false;
    await _out.close();
  }

  @override
  Future<({String? path, Uint8List? bytes})> finish() async {
    await _close();
    return (path: _file.path, bytes: null);
  }

  @override
  Future<void> discard() async {
    await _close();
    await _delete(_folder);
  }
}

Future<void> _delete(Directory folder) async {
  try {
    await folder.delete(recursive: true);
  } on FileSystemException {
    // The system empties its temporary folder by itself.
  }
}

/// The received file at [path].
Future<Uint8List> readHandoverFile(String path) => File(path).readAsBytes();

/// Throws the received file at [path] away.
Future<void> deleteHandoverFile(String path) => _delete(File(path).parent);

/// SHA-256 of the file at [path], read piece by piece.
String _hashOf(String path) {
  final digest = _DigestSink();
  final hasher = sha256.startChunkedConversion(digest);
  final file = File(path).openSync();
  try {
    while (true) {
      final piece = file.readSync(1024 * 1024);
      if (piece.isEmpty) break;
      hasher.add(piece);
    }
  } finally {
    file.closeSync();
  }
  hasher.close();
  return '${digest.value}';
}

final class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// A small server for one handover: the web app and the routes of
/// [handleHandover]. Never behind the internet relay.
final class HandoverServer {
  HandoverServer._(
    this.session,
    this.links,
    this._server,
    this._folder,
    this._log,
  );

  final HandoverSession session;

  /// Links for the receiver, the most reachable address first.
  final List<Uri> links;
  final HttpServer _server;
  final Directory _folder;
  final void Function(String message)? _log;
  Timer? _expiry;
  var _stopped = false;

  /// Next to the ports of a game and of shared editing.
  static const preferredPort = 8091;

  /// Offers what [file] makes: it writes to the given path and returns
  /// `null`, or returns the bytes, which then leave the memory for that file.
  /// [media] are the media of a library beside it (#222).
  static Future<HandoverServer> start({
    required Future<Uint8List?> Function(String path) file,
    required HandoverOffer Function(String sha256, int bytes) offer,
    HandoverMedia? media,
    WebClientBundle? webClient,
    int port = preferredPort,
    void Function(String message)? log,
  }) async {
    final folder = await Directory.systemTemp.createTemp('quizmo-handover');
    final source = File('${folder.path}/outgoing');
    final HandoverSession session;
    try {
      if (await file(source.path) case final bytes?) {
        await source.writeAsBytes(bytes, flush: true);
      }
      // Not a closure here: it would take [media] along, which no isolate takes.
      final hash = await computeInBackground(_hashOf, source.path);
      session = HandoverSession(offer(hash, await source.length()));
    } on Object {
      await _delete(folder);
      rethrow;
    }
    final static = webClient != null && await webClient.prepare() > 0
        ? createWebClientHandler(webClient)
        : (Request _) => Response.notFound('Web app unavailable');
    FutureOr<Response> handler(Request request) =>
        request.url.path.startsWith('api/')
        ? handleHandover(request, session, source.openRead, media)
        : static(request);
    HttpServer server;
    try {
      server = await shelf_io.serve(handler, InternetAddress.anyIPv4, port);
    } on SocketException {
      server = await shelf_io.serve(handler, InternetAddress.anyIPv4, 0);
    }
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
    final addresses = sortLanAddresses(candidates)
        .where(isLocalNetworkHost)
        .toList();
    log?.call('Übergabe gestartet.');
    final result = HandoverServer._(
      session,
      [
        for (final address
            in addresses.isEmpty ? [kLoopbackAddress] : addresses)
          handoverLinkFor(
            Uri(scheme: 'http', host: address, port: server.port),
            session.token,
          ),
      ],
      server,
      folder,
      log,
    );
    // Looking at the phase ends an expired session.
    result._expiry = Timer(
      session.lifetime + const Duration(seconds: 1),
      () => session.phase,
    );
    return result;
  }

  /// Ends the handover: the link and the temporary file are gone.
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _expiry?.cancel();
    await session.close();
    await _server.close(force: true);
    await _delete(_folder);
    _log?.call('Übergabe beendet.');
  }
}
