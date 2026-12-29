import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/core/net/sealed_channel.dart';
import 'package:quizmo/core/protocol/messages.dart';

void main() {
  final key = randomBytes(32);
  const prologue = [1, 2, 3];

  /// A guest and its host end, joined by [toGuest].
  Future<
    ({
      SealedHostEnd host,
      SealedGuestEnd guest,
      StreamController<dynamic> toGuest,
      List<String> fromGuest,
      List<String> seen,
      List<bool> damaged,
    })
  >
  pair(SharedSeal shared) async {
    final toGuest = StreamController<dynamic>();
    final fromGuest = <String>[];
    final hello = Completer<String>();
    final damaged = <bool>[];
    final guest = SealedGuestEnd(
      frames: toGuest.stream,
      send: (frame) {
        fromGuest.add(frame);
        if (!hello.isCompleted) hello.complete(frame);
      },
      roomKey: key,
      prologue: prologue,
      onDamaged: () => damaged.add(true),
    );
    final seen = <String>[];
    guest.frames.listen(seen.add);
    final (host, answer) = await SealedHostEnd.accept(
      await hello.future,
      roomKey: key,
      prologue: prologue,
      shared: shared,
    );
    toGuest.add(answer);
    return (
      host: host,
      guest: guest,
      toGuest: toGuest,
      fromGuest: fromGuest,
      seen: seen,
      damaged: damaged,
    );
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 150));

  test('frames of any size arrive in order, in both directions', () async {
    final link = await pair(SharedSeal());
    final sent = ['', 'ä' * 40000, for (var i = 0; i < 50; i++) '$i'];
    for (final text in sent) {
      link.host.send(text, link.toGuest.add);
      link.guest.add(text);
    }
    await settle();
    expect(link.seen, sent);
    final received = <String>[];
    for (final frame in link.fromGuest.skip(1)) {
      link.host.receive(frame, received.add, () => fail('damaged'));
    }
    await settle();
    expect(received, sent);
  });

  test('one shared part serves many guests, each with its own rest', () async {
    final shared = SharedSeal();
    final links = [for (var i = 0; i < 3; i++) await pair(shared)];
    final frames = <SplicedFrame>[];
    for (final (i, link) in links.indexed) {
      link.host.sendSpliced(
        SplicedFrame(head: '{"$i":', shared: '"all of us"', tail: '}'),
        (frame) {
          frames.add(frame);
          link.toGuest.add(frame.joined);
        },
      );
    }
    await settle();
    expect(frames.map((frame) => frame.shared).toSet(), hasLength(1));
    for (final (i, link) in links.indexed) {
      expect(link.seen, ['{"$i":"all of us"}']);
    }
  });

  test('repeated, lost, exchanged and shortened frames are noticed', () async {
    Future<void> refused(
      List<String> Function(List<String> frames) change, {
      int shown = 0,
    }) async {
      final shared = SharedSeal();
      final link = await pair(shared);
      final frames = <String>[];
      link.host
        ..send('one', frames.add)
        ..send('x' * 70000, frames.add)
        ..sendSpliced(
          const SplicedFrame(head: 'a', shared: 'b', tail: 'c'),
          (frame) => frames.add(frame.joined),
        )
        ..sendSpliced(
          const SplicedFrame(head: 'd', shared: 'e', tail: 'f'),
          (frame) => frames.add(frame.joined),
        );
      await settle();
      change(frames).forEach(link.toGuest.add);
      await settle();
      expect(link.damaged, [true]);
      expect(link.seen, hasLength(shown));
    }

    await refused((f) => [f[0], f[0]], shown: 1);
    await refused((f) => [f[1]]);
    await refused((f) => ['plain text']);
    await refused((f) => ['{"type":"error","code":"roomFull","message":""}']);
    // Cut exactly between two messages of the encryption.
    await refused((f) => [f[0], f[1].substring(0, 65535 ~/ 3 * 4)], shown: 1);
    // The shared part of another snapshot, or none.
    await refused(
      (f) => [f[0], f[1], '${f[2].split('.')[0]}.${f[3].split('.')[1]}'],
      shown: 2,
    );
    await refused((f) => [f[0], f[1], f[2].split('.')[0]], shown: 2);
  });
}
