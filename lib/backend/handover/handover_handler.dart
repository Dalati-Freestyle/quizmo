/// The HTTP routes of one handover (#176) below `/api/handover/<token>/`.
library;

import 'dart:async';
import 'dart:convert';

import 'package:shelf/shelf.dart';

import '../../core/handover/handover_session.dart';
import '../../core/models/media_attachment.dart' show mediaChunkBytes;

/// Reads the bytes from [start] to [end] (exclusive) of the offered file.
typedef HandoverRead = Stream<List<int>> Function(int start, int end);

/// A medium of an offered library by its id, `null` for any other id.
typedef HandoverMedia = ({int bytes, HandoverRead read})? Function(String id);

/// Answers the receiver of [session]. A wrong, used or expired token gets the
/// same 404 as any other address.
Future<Response> handleHandover(
  Request request,
  HandoverSession session,
  HandoverRead read, [
  HandoverMedia? media,
]) async {
  final gone = Response.notFound('Not found');
  final segments = request.url.pathSegments;
  if (segments
      case ['api', 'handover', final token, final action, ...final rest]
      when rest.isEmpty || (action == 'media' && rest.length == 1)) {
    final receiver = request.url.queryParameters['receiver'];
    final isReceiver = session.isReceiver(receiver);
    // The receiver still learns that it was denied; everybody else does not
    // even learn that there was a handover.
    if (!session.opens(token) && !(isReceiver && token == session.token)) {
      return gone;
    }
    Response json(Map<String, Object?> value) => Response.ok(
      jsonEncode(value),
      headers: const {
        'content-type': 'application/json; charset=utf-8',
        'cache-control': 'no-store',
      },
    );
    switch ((request.method, action)) {
      case ('GET', 'offer') when session.phase == HandoverPhase.open:
        return json(session.offer.toJson());
      case ('POST', 'ask'):
        final body = await request.readAsString().timeout(
          const Duration(seconds: 5),
        );
        if (body.length > 1000) return Response(413);
        Object? decoded;
        try {
          decoded = jsonDecode(body);
        } on FormatException {
          return Response.badRequest();
        }
        final device = decoded is Map ? decoded['device'] : null;
        final key = session.ask(device is String ? device : '');
        return key == null ? gone : json({'receiver': key});
      case ('GET', 'phase') when isReceiver:
        return json({'phase': session.phase.name});
      case ('GET', 'file')
          when isReceiver && session.phase == HandoverPhase.sending:
        return _range(
          request,
          session.offer.bytes,
          read,
          (start, piece) => session.pieceSent(start + piece),
        );
      case ('GET', 'media')
          when isReceiver &&
              rest.length == 1 &&
              session.phase == HandoverPhase.sending:
        final medium = media?.call(rest.single);
        return medium == null
            ? gone
            : _range(
                request,
                medium.bytes,
                medium.read,
                (_, piece) => session.mediumSent(piece),
              );
      case ('POST', 'done') when isReceiver:
        session.finish(ok: true);
        return Response(204);
      case ('POST', 'cancel') when isReceiver:
        session.finish(ok: false);
        return Response(204);
    }
  }
  return gone;
}

/// One `range` of at most [mediaChunkBytes] of [total] bytes; [sent] hears of
/// every piece that goes out.
Response _range(
  Request request,
  int total,
  HandoverRead read,
  void Function(int start, int piece) sent,
) {
  final range = RegExp(r'^bytes=(\d+)-(\d+)$')
      .firstMatch(request.headers['range'] ?? '');
  final start = int.tryParse(range?.group(1) ?? '');
  final last = int.tryParse(range?.group(2) ?? '');
  if (start == null ||
      last == null ||
      last < start ||
      last >= total ||
      last - start >= mediaChunkBytes) {
    return Response(416);
  }
  return Response(
    206,
    body: read(start, last + 1).map((piece) {
      sent(start, piece.length);
      return piece;
    }),
    headers: {
      'content-type': 'application/octet-stream',
      'content-length': '${last - start + 1}',
      'content-range': 'bytes $start-$last/$total',
      'cache-control': 'no-store',
      'x-content-type-options': 'nosniff',
    },
  );
}
