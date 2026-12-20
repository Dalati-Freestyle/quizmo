/// Handing a file to one other device in the LAN (#176).
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quizmo/backend/handover/handover_platform_io.dart';
import 'package:quizmo/core/data/background.dart';
import 'package:quizmo/core/handover/handover_client.dart';
import 'package:quizmo/core/handover/handover_session.dart';

final _file = Uint8List.fromList([
  for (var i = 0; i < 250000; i++) (i * 7 + i ~/ 256) & 0xFF,
]);

HandoverOffer _offer([String sha = 'x']) => HandoverOffer(
  title: 'Quiz',
  kind: HandoverKind.quiz,
  items: 3,
  bytes: _file.length,
  sha256: sha,
);

void main() {
  group('a link', () {
    const token = '0123456789abcdef0123456789abcdef';
    test('round trip, also as app link', () {
      final link = handoverLinkFor(Uri.parse('http://192.168.2.5:8091'), token);
      expect(handoverTokenOf(link), token);
      expect(parseHandoverLink(' $link '), link);
      expect(parseHandoverLink('${handoverAppLink(link)}'), link);
    });
    test('never leaves the local network', () {
      for (final host in [
        '8.8.8.8',
        'example.com',
        '172.32.0.1',
        '192.168.1.1.evil.com',
        '192.168.1.999',
      ]) {
        expect(
          parseHandoverLink('http://$host/?view=handover&handover=$token'),
          isNull,
          reason: host,
        );
      }
      expect(
        parseHandoverLink('http://192.168.1.2/?view=handover&handover=abc'),
        isNull,
      );
      expect(parseHandoverLink('quizmo://other?link=x'), isNull);
      expect(isLocalNetworkHost('172.16.4.4'), isTrue);
    });
  });

  test('a session ends by time, but not a running transfer', () {
    var now = DateTime(2026);
    final session = HandoverSession(_offer(), now: () => now);
    expect(session.opens(session.token), isTrue);
    expect(session.opens('0' * 32), isFalse);
    final receiver = session.ask('Phone')!;
    expect(session.ask('Second'), isNull);
    expect(session.isReceiver(receiver), isTrue);
    now = now.add(const Duration(minutes: 11));
    expect(session.phase, HandoverPhase.expired);
    session.decide(allow: true);
    expect(session.phase, HandoverPhase.expired);

    now = DateTime(2026);
    final other = HandoverSession(_offer(), now: () => now);
    other.ask('Phone');
    other.decide(allow: true);
    now = now.add(const Duration(hours: 1));
    expect(other.phase, HandoverPhase.sending);
    other.finish(ok: true);
    expect(other.phase, HandoverPhase.done);
  });

  test('only the path goes to the background, not the media', () async {
    runBackgroundWorkInline = false; // the real isolate
    addTearDown(() => runBackgroundWorkInline = true);
    // Like the library service, which holds a future: no isolate takes it.
    final unsendable = Completer<void>().future;
    final server = await HandoverServer.start(
      file: (_) async => _file,
      offer: (hash, _) => _offer(hash),
      media: (_) {
        unsendable.ignore();
        return null;
      },
      port: 0,
    );
    addTearDown(server.stop);
    expect(server.session.offer.sha256, '${sha256.convert(_file)}');
  });

  group('between two devices', () {
    late HandoverServer server;
    final logs = <String>[];
    late Uri link;

    setUp(() async {
      logs.clear();
      server = await HandoverServer.start(
        file: (_) async => _file,
        offer: (hash, _) => _offer(hash),
        port: 0,
        log: logs.add,
      );
      link = server.links.first.replace(host: '127.0.0.1');
    });
    tearDown(() => server.stop());

    HandoverClient client() => HandoverClient(
      link,
      pollInterval: const Duration(milliseconds: 20),
      pieceBytes: 64 * 1024,
    );

    /// Answers the next device that asks.
    void answer({required bool allow}) => server.session.changes
        .firstWhere((phase) => phase == HandoverPhase.asked)
        .then((_) => server.session.decide(allow: allow));

    test('the file arrives piece by piece, then the link is dead', () async {
      answer(allow: true);
      final receiver = client();
      final offer = await receiver.offer();
      expect(offer.title, 'Quiz');
      await receiver.ask('My phone');
      expect(server.session.device, 'My phone');
      final progress = <int>[];
      final result = await receiver.fetch(
        offer,
        await createHandoverSink(),
        onProgress: progress.add,
      );
      expect(await readHandoverFile(result.path!), _file);
      expect(progress, hasLength(4));
      expect(server.session.sent, _file.length);
      expect(server.session.phase, HandoverPhase.done);
      await deleteHandoverFile(result.path!);
      expect(File(result.path!).existsSync(), isFalse);
      await expectLater(client().offer(), throwsA(HandoverException.gone));
      await server.stop();
      expect(logs, ['Übergabe gestartet.', 'Übergabe beendet.']);
    });

    test('nothing without the right token, key and permission', () async {
      Future<int> get(String path, [Map<String, String>? headers]) async =>
          (await http.get(link.resolve(path), headers: headers)).statusCode;
      expect(await get('/api/handover/${'0' * 32}/offer'), 404);
      final base = '/api/handover/${server.session.token}';
      expect(await get('$base/offer'), 200);
      expect(await get('$base/file', {'range': 'bytes=0-9'}), 404);
      final key = server.session.ask('Phone')!;
      // Asked, but not allowed yet.
      expect(
        await get('$base/file?receiver=$key', {'range': 'bytes=0-9'}),
        404,
      );
      // A second device gets nothing any more.
      expect(await get('$base/offer'), 404);
      await expectLater(client().ask('Other'), throwsA(HandoverException.gone));
      server.session.decide(allow: true);
      expect(await get('$base/file', {'range': 'bytes=0-9'}), 404);
      expect(
        await get('$base/file?receiver=$key', {'range': 'bytes=0-9'}),
        206,
      );
      expect(await get('$base/file?receiver=$key'), 416);
      expect(
        await get('$base/file?receiver=$key', {'range': 'bytes=5-999999'}),
        416,
      );
    });

    test('a no of the sender is told', () async {
      answer(allow: false);
      await expectLater(
        client().ask('Phone'),
        throwsA(HandoverException.denied),
      );
      await expectLater(client().offer(), throwsA(HandoverException.gone));
    });

    test('a broken transfer leaves nothing behind', () async {
      answer(allow: true);
      final receiver = client();
      final offer = await receiver.offer();
      await receiver.ask('Phone');
      final sink = _WatchedSink(await createHandoverSink());
      await expectLater(
        receiver.fetch(offer, sink, onProgress: (_) => server.session.cancel()),
        throwsA(isA<HandoverException>()),
      );
      expect(sink.discarded, isTrue);
      expect(server.session.phase, HandoverPhase.cancelled);
    });

    test('a file that is not the offered one is refused', () async {
      answer(allow: true);
      final receiver = client();
      await receiver.offer();
      await receiver.ask('Phone');
      final sink = _WatchedSink(await createHandoverSink());
      await expectLater(
        receiver.fetch(_offer('wrong'), sink),
        throwsA(HandoverException.damaged),
      );
      expect(sink.discarded, isTrue);
    });
  });
}

class _WatchedSink implements HandoverSink {
  _WatchedSink(this._inner);
  final HandoverSink _inner;
  bool discarded = false;
  @override
  Future<void> add(Uint8List piece) => _inner.add(piece);
  @override
  Future<({String? path, Uint8List? bytes})> finish() => _inner.finish();
  @override
  Future<void> discard() {
    discarded = true;
    return _inner.discard();
  }
}
