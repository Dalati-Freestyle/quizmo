/// The meme sets of a party for players in the LAN (#209): a player who lacks
/// sets downloads their archive straight from the host, in pieces.
///
/// One archive per set (`?set=<id>`): `GET /api/memes/archive` says what is
/// offered (`202` while the host still writes the file, `404` when there is
/// nothing), `GET /api/memes/archive/file` answers one `range` of at most
/// [mediaChunkBytes]. Only the embedded LAN host
/// offers this; the internet relay never does.
library;

import 'dart:async';
import 'dart:convert';

import 'package:shelf/shelf.dart';

import '../../core/models/media_attachment.dart' show mediaChunkBytes;

/// The written archive of the party's sets.
final class MemeArchiveFile {
  /// Creates the description of a written archive.
  const MemeArchiveFile({
    required this.name,
    required this.bytes,
    required this.sha256,
    required this.read,
  });

  /// A name for the archive (the party), shown while importing.
  final String name;

  /// The size of the file.
  final int bytes;

  /// The SHA-256 of the whole file, hex.
  final String sha256;

  /// Reads the bytes from `start` to `end` (exclusive).
  final Stream<List<int>> Function(int start, int end) read;
}

/// Writes the archives on demand and keeps them for every player who asks.
abstract interface class MemeArchiveOffer {
  /// The archive of the party's set [setId], written on the first call;
  /// `null` when the party has no such set this host can give.
  Future<MemeArchiveFile?> archive(String setId);

  /// Whether the party plays the set [setId] from this host; cheap, writes
  /// nothing (asked before the button is shown).
  bool offers(String setId);
}

/// How long the info request waits for the file before it answers `202`.
const Duration memeArchiveInfoWait = Duration(seconds: 2);

/// Answers `/api/memes/archive` and `/api/memes/archive/file`.
///
/// [joined] says whether a player of this party sent the request (see
/// `joinedPlayerOf`): nobody else on the Wi-Fi gets anything, not even the
/// answer whether a set is offered.
Future<Response> handleMemeArchive(
  Request request,
  MemeArchiveOffer? offer, {
  required bool file,
  required bool joined,
  Duration wait = memeArchiveInfoWait,
}) async {
  final setId = request.url.queryParameters['set'];
  if (!joined || offer == null || setId == null || setId.isEmpty) {
    return Response.notFound('Not found');
  }
  const noStore = {'cache-control': 'no-store'};
  if (!file && request.url.queryParameters.containsKey('check')) {
    return offer.offers(setId)
        ? Response.ok(
            jsonEncode({'offered': true}),
            headers: {...noStore, 'content-type': 'application/json'},
          )
        : Response.notFound('Not found');
  }
  final MemeArchiveFile? archive;
  if (file) {
    archive = await offer.archive(setId);
  } else {
    final pending = offer.archive(setId);
    final ready = await Future.any<Object?>([
      pending,
      Future<Object?>.delayed(wait, () => _waiting),
    ]);
    if (identical(ready, _waiting)) {
      // Still being written; the player asks again.
      unawaited(pending.then<void>((_) {}, onError: (_) {}));
      return Response(
        202,
        body: jsonEncode({'preparing': true}),
        headers: {...noStore, 'content-type': 'application/json'},
      );
    }
    archive = ready as MemeArchiveFile?;
  }
  if (archive == null) return Response.notFound('Not found');
  if (!file) {
    return Response.ok(
      jsonEncode({
        'name': archive.name,
        'bytes': archive.bytes,
        'sha256': archive.sha256,
      }),
      headers: {...noStore, 'content-type': 'application/json; charset=utf-8'},
    );
  }
  final range = RegExp(r'^bytes=(\d+)-(\d+)$')
      .firstMatch(request.headers['range'] ?? '');
  final start = int.tryParse(range?.group(1) ?? '');
  final last = int.tryParse(range?.group(2) ?? '');
  final total = archive.bytes;
  if (start == null ||
      last == null ||
      last < start ||
      last >= total ||
      last - start >= mediaChunkBytes) {
    return Response(416, headers: {'content-range': 'bytes */$total'});
  }
  return Response(
    206,
    body: archive.read(start, last + 1),
    headers: {
      ...noStore,
      'content-type': 'application/zip',
      'content-length': '${last - start + 1}',
      'content-range': 'bytes $start-$last/$total',
      'x-content-type-options': 'nosniff',
    },
  );
}

const Object _waiting = Object();
