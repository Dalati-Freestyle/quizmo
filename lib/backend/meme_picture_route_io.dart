/// Meme pictures from the LAN host: `GET /api/memes/picture/<sha256>` answers
/// with one picture, video or poster, unchanged and streamed from the host's
/// media store file. A joined player of a streamed party (experimental, #211)
/// gets what it may hold now ([MemeState.mayStream]), a watching TV (#192) in
/// every party what it shows ([MemeState.mayShowOnTv]). Everything else is a plain 404, as if the route did not exist.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';

import '../core/data/media_store_io.dart' show FileMediaSource;
import '../core/engine/quiz_engine_bloc.dart';
import '../core/models/models.dart';
import '../core/net/meme_server_store.dart' show MemeServerStore;
import 'handlers/player_credential.dart';
import 'meme_archive_offer_io.dart' show MemeLibraryLoader;

/// The picture route of one embedded server.
final class MemePictureRoute {
  /// Creates the route; [engine] is asked on every request, so the next quiz
  /// of a lobby is served by its own engine.
  MemePictureRoute({
    required this.engine,
    required this.library,
    this.fixedSets,
  });

  /// The engine of the quiz on stage.
  final QuizEngineBloc Function() engine;

  /// The host's meme library.
  final MemeLibraryLoader library;

  /// The host's access to the fixed sets of its server (#228), for templates
  /// that are not in its library.
  final Future<MemeServerStore?> Function()? fixedSets;

  /// Parallel requests one device may have; more wait for a moment (429).
  static const maxParallel = 3;

  static final _assetId = RegExp(r'^[0-9a-f]{64}$');
  final _inFlight = <String, int>{};

  /// Answers [request] for the asset [id].
  Future<Response> handle(Request request, String id) async {
    final gone = Response.notFound('Not found');
    final engine = this.engine();
    final meme = engine.state.game.meme;
    if (meme == null || !_assetId.hasMatch(id)) return gone;
    final tv = engine.access.spectatorOf(request.headers[tvCredentialHeader]);
    final player = tv == null && meme.streamed
        ? joinedPlayerOf(request, engine)
        : null;
    if (tv == null && player == null) return gone;
    // Who asks, for the limit; a connection id is never a player id.
    final device = player ?? 'tv:$tv';
    final template =
        meme.templates[id] ??
        meme.templates.values.where((t) => t.poster?.id == id).firstOrNull;
    if (template == null ||
        !(player == null
            ? meme.mayShowOnTv(template.id)
            : meme.mayStream(player, template.id))) {
      return gone;
    }
    if ((_inFlight[device] ?? 0) >= maxParallel) {
      return Response(429, headers: const {'retry-after': '1'});
    }
    final image = (await library()).images[template.id];
    final source = image ?? template;
    final asset = template.id == id ? source.asset : source.poster;
    if (asset == null || asset.id != id) return gone;
    final file = _fileOf(asset);
    final int length;
    final Stream<List<int>> body;
    if (file != null) {
      length = await file.length();
      body = file.openRead();
    } else {
      final bytes = asset.bytes ?? await _fixed(id);
      if (bytes == null) return gone;
      length = bytes.length;
      body = Stream<List<int>>.value(bytes);
    }
    _inFlight[device] = (_inFlight[device] ?? 0) + 1;
    return Response.ok(
      _counted(body, device),
      headers: {
        'content-type': asset.mimeType,
        'content-length': '$length',
        // The bytes of an id never change; the device keeps its own cache.
        'cache-control': 'private, max-age=86400, immutable',
        'x-content-type-options': 'nosniff',
      },
    );
  }

  Future<Uint8List?> _fixed(String id) async {
    try {
      return await (await fixedSets?.call())?.asset(id);
    } on Object {
      return null;
    }
  }

  /// The file behind [asset] when the store holds it on disk.
  static File? _fileOf(MediaAsset asset) {
    if (asset.source case FileMediaSource(:final path, :final movedTo)) {
      for (final candidate in [path, ?movedTo]) {
        final file = File(candidate);
        if (file.existsSync()) return file;
      }
    }
    return null;
  }

  Stream<List<int>> _counted(Stream<List<int>> body, String device) async* {
    try {
      yield* body;
    } finally {
      final left = (_inFlight[device] ?? 1) - 1;
      if (left <= 0) {
        _inFlight.remove(device);
      } else {
        _inFlight[device] = left;
      }
    }
  }
}
