/// The relay's part of self-paced play (#113): stores published runs on disk
/// (`QUIZMO_DATA_DIR`), so a restart loses no participation, and answers the
/// players' requests. Solutions stay here until the deadline.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';

import '../core/models/models.dart';
import '../core/selfpaced/self_paced.dart';

final class SelfPacedHost {
  SelfPacedHost({this.directory, DateTime Function()? now, this.accessKey})
    : _now = now ?? DateTime.now;

  /// Where runs are kept; `null` keeps them in memory only.
  final Directory? directory;
  final DateTime Function() _now;
  final String? accessKey;
  final Map<String, SelfPacedRun> _runs = {};
  final Map<String, Timer> _writes = {};

  /// Runs are deleted this long after their deadline.
  static const keep = Duration(days: 30);

  Future<void> load() async {
    final dir = directory;
    if (dir == null || !await dir.exists()) return;
    await for (final file in dir.list()) {
      if (file is! File || !file.path.endsWith('.selfpaced.json')) continue;
      try {
        final run = SelfPacedRun.fromJson(
          jsonDecode(await file.readAsString()) as JsonMap,
        );
        if (_now().difference(run.deadline) < keep) {
          _runs[run.id] = run;
        } else {
          await file.delete();
        }
      } on Object {
        // A damaged file is skipped.
      }
    }
  }

  void _save(SelfPacedRun run) {
    final dir = directory;
    if (dir == null) return;
    _writes[run.id]?.cancel();
    _writes[run.id] = Timer(const Duration(milliseconds: 300), () async {
      _writes.remove(run.id);
      try {
        await dir.create(recursive: true);
        final file = File('${dir.path}/${run.id}.selfpaced.json');
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(jsonEncode(run.toJson()), flush: true);
        await temp.rename(file.path);
      } on Object catch (error) {
        stderr.writeln('Self-paced run ${run.id} not saved: $error');
      }
    });
  }

  Future<void> flush() async {
    for (final id in _writes.keys.toList()) {
      _writes.remove(id)?.cancel();
      final run = _runs[id];
      if (run == null || directory == null) continue;
      await directory!.create(recursive: true);
      await File('${directory!.path}/$id.selfpaced.json')
          .writeAsString(jsonEncode(run.toJson()), flush: true);
    }
  }

  Response _json(Object body, {int status = 200}) => Response(
    status,
    body: jsonEncode(body),
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
    },
  );

  /// Publishing: the quiz arrives in pieces over a socket (large media).
  Handler get publishHandler => webSocketHandler((channel, _) {
    final pieces = <String?>[];
    var count = 0;
    var total = 0;
    channel.stream.listen((dynamic frame) {
      if (frame is! String || frame.length > 1024 * 1024) return;
      final json = jsonDecode(frame);
      switch (json) {
        case {
          'type': 'chunk',
          'index': final int index,
          'count': final int expected,
          'data': final String data,
        }:
          if (expected < 1 ||
              expected > 4000 ||
              index < 0 ||
              index >= expected) {
            return;
          }
          if (count != expected) {
            count = expected;
            pieces
              ..clear()
              ..addAll(List<String?>.filled(expected, null));
          }
          total += data.length;
          if (total > 300 * 1024 * 1024) {
            channel.sink.add(jsonEncode({'type': 'error', 'error': 'size'}));
            unawaited(channel.sink.close());
            return;
          }
          pieces[index] = data;
          if (pieces.any((piece) => piece == null)) return;
          try {
            final body = jsonDecode(pieces.join()) as JsonMap;
            final quiz = Quiz.fromJson(body.readObject('quiz'));
            final deadline = DateTime.fromMicrosecondsSinceEpoch(
              body.readInt('deadlineMicros'),
              isUtc: true,
            );
            if (!deadline.isAfter(_now())) throw const FormatException('past');
            final (run, ownerKey) = SelfPacedRun.publish(
              quiz,
              deadline,
              _now(),
            );
            if (run.questions.isEmpty) {
              throw const FormatException('no playable questions');
            }
            _runs[run.id] = run;
            _save(run);
            channel.sink.add(
              jsonEncode({
                'type': 'published',
                'id': run.id,
                'ownerKey': ownerKey,
                'questions': run.questions.length,
                'accessKey': ?accessKey,
              }),
            );
          } on Object catch (error) {
            channel.sink.add(jsonEncode({'type': 'error', 'error': '$error'}));
          }
          unawaited(channel.sink.close());
      }
    });
  });

  /// `selfpaced/<id>/<action>`; `null` when the path is not ours.
  Future<Response?> handle(Request request) async {
    final segments = request.url.pathSegments;
    if (segments.length != 3 || segments.first != 'selfpaced') return null;
    final run = _runs[segments[1]];
    if (run == null) return _json({'error': 'unknown'}, status: 404);
    final now = _now();
    if (segments[2] == 'info' && request.method == 'GET') {
      return _json({
        'title': run.quiz.name,
        'description': run.quiz.description,
        'deadlineMicros': run.deadline.microsecondsSinceEpoch,
        'questions': run.questions.length,
        'over': run.isOver(now),
        'nowMicros': now.microsecondsSinceEpoch,
      });
    }
    if (request.method != 'POST') return Response(405);
    final raw = await request.readAsString();
    if (raw.length > 64 * 1024) return Response(413);
    final JsonMap body;
    try {
      body = jsonDecode(raw) as JsonMap;
    } on Object {
      return Response.badRequest();
    }
    SelfPacedParticipant? participant() => run.participant(
      body['participantId'] as String? ?? '',
      body['token'] as String? ?? '',
    );
    switch (segments[2]) {
      case 'join':
        final joined = run.join(
          body['name'] as String? ?? '',
          body['device'] as String? ?? '',
          now,
        );
        if (joined.error case final error?) {
          return _json({'error': error}, status: 409);
        }
        _save(run);
        return _json({'participantId': joined.id, 'token': joined.token});
      case 'current':
        final p = participant();
        if (p == null) return _json({'error': 'auth'}, status: 403);
        final step = run.current(p, now);
        _save(run);
        return _json(switch (step) {
          SelfPacedQuestion(
            :final question,
            :final number,
            :final count,
            :final endsAt,
          ) =>
            {
              'question': question.forWire(reveal: false).toJson(),
              'number': number,
              'count': count,
              'endsAtMicros': endsAt.microsecondsSinceEpoch,
              'nowMicros': now.microsecondsSinceEpoch,
            },
          SelfPacedDone(:final points) => {'done': true, 'points': points},
        });
      case 'answer':
        final p = participant();
        if (p == null) return _json({'error': 'auth'}, status: 403);
        try {
          final error = run.answer(
            p,
            AnswerSubmission.fromJson(body.readObject('answer')),
            now,
          );
          _save(run);
          return error == null
              ? _json({'ok': true})
              : _json({'error': error}, status: 409);
        } on Object {
          return Response.badRequest();
        }
      case 'results':
        if (run.isOver(now)) return _json(run.results());
        if (run.isOwner(body['ownerKey'] as String? ?? '')) {
          return _json({'progress': run.progress()});
        }
        return _json({'error': 'early'}, status: 403);
    }
    return Response.notFound('Not found');
  }

  /// Uploaded media of a run by asset id, built once per run.
  final Map<String, Map<String, MediaAsset>> _assets = {};

  static Map<String, MediaAsset> _indexMedia(Object? json) {
    final found = <String, MediaAsset>{};
    void walk(Object? value) {
      if (value is List) {
        value.forEach(walk);
      } else if (value is Map<String, Object?>) {
        if (value case {
          'id': final String id,
          'mimeType': final String mime,
          'data': final String data,
        }) {
          found[id] = MediaAsset(id: id, mimeType: mime, data: data);
          return;
        }
        value.values.forEach(walk);
      }
    }

    walk(json);
    return found;
  }

  /// Media of a run for `rooms/sp-<id>/api/media/<asset>?access=<p>.<token>`.
  Response? media(Request request, String room, String assetId) {
    if (!room.startsWith('sp-')) return null;
    final run = _runs[room.substring(3)];
    if (run == null) return Response.notFound('Unknown');
    final access = (request.url.queryParameters['access'] ?? '').split('.');
    final p = access.length == 2 ? run.participant(access[0], access[1]) : null;
    if (!run.mayLoad(p, assetId, _now())) return Response.forbidden('Hidden');
    final asset = _assets.putIfAbsent(
      run.id,
      () => _indexMedia(run.quiz.toJson()),
    )[assetId];
    final bytes = asset?.bytes;
    if (asset == null || bytes == null) return Response.notFound('Unknown');
    final match = RegExp(r'^bytes=(\d+)-')
        .firstMatch(request.headers['range'] ?? '');
    final start = int.tryParse(match?.group(1) ?? '') ?? 0;
    if (start >= bytes.length) return Response(416);
    final end = (start + mediaChunkBytes).clamp(0, bytes.length);
    return Response(
      206,
      body: bytes.sublist(start, end),
      headers: {
        'content-type': asset.mimeType,
        'content-length': '${end - start}',
        'content-range': 'bytes $start-${end - 1}/${bytes.length}',
        'accept-ranges': 'bytes',
        'cache-control': 'no-store',
      },
    );
  }
}
