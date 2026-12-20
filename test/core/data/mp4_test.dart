/// The MP4 container around moving memes: reading templates, writing what a
/// browser encoded, and the index in front of the pictures.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/mp4.dart';

/// Where the first box called [name] starts, at any depth.
int _at(Uint8List bytes, String name) {
  for (var i = 4; i + 4 <= bytes.length; i++) {
    if (String.fromCharCodes(bytes, i, i + 4) == name) return i - 4;
  }
  return -1;
}

Uint8List _video({List<int> order = const [0, 1, 2], int size = 10}) =>
    writeMp4(
      pictures: [
        for (final (index, frame) in order.indexed)
          (
            data: Uint8List(size)..fillRange(0, size, 100 + frame),
            time: frame * 40000,
            duration: 40000,
            key: index == 0,
          ),
      ],
      avcConfig: Uint8List.fromList([1, 100, 0, 42, 255, 224, 0]),
      width: 320,
      height: 180,
    );

/// [mp4] with its index behind the pictures, like Windows and Android write
/// it.
Uint8List _indexLast(Uint8List mp4) {
  final data = ByteData.sublistView(mp4);
  final moov = _at(mp4, 'moov');
  final size = data.getUint32(moov);
  final result = Uint8List.fromList([
    ...mp4.sublist(0, moov),
    ...mp4.sublist(moov + size),
    ...mp4.sublist(moov, moov + size),
  ]);
  final offset = _at(result, 'stco') + 16;
  final view = ByteData.sublistView(result);
  view.setUint32(offset, view.getUint32(offset) - size);
  return result;
}

int _firstPicture(Uint8List mp4) =>
    ByteData.sublistView(mp4).getUint32(_at(mp4, 'stco') + 16);

void main() {
  test('a template tells its size and its frame times', () {
    final video = readMp4Video(
      File('test/fixtures/meme_loop.mp4').readAsBytesSync(),
    )!;
    expect((video.width, video.height, video.rotation), (32, 16, 0));
    // Four frames a second, reordered by the encoder, start at 0.
    expect(video.frameTimes.take(4), [0, 250000, 500000, 750000]);
    expect(video.duration, video.frameTimes.length * 250000);
  });

  test('a turned video is as wide as it is shown', () {
    final bytes = _video();
    final matrix = _at(bytes, 'tkhd') + 8 + 40;
    final data = ByteData.sublistView(bytes);
    void turn(int a, int b, int c, int d) {
      for (final (at, value) in [(0, a), (4, b), (12, c), (16, d)]) {
        data.setInt32(matrix + at, value * 0x10000);
      }
    }

    turn(0, 1, -1, 0);
    var video = readMp4Video(bytes)!;
    expect((video.width, video.height, video.rotation), (180, 320, 90));
    turn(-1, 0, 0, -1);
    video = readMp4Video(bytes)!;
    expect((video.width, video.height, video.rotation), (320, 180, 180));
    turn(0, -1, 1, 0);
    video = readMp4Video(bytes)!;
    expect((video.width, video.height, video.rotation), (180, 320, 270));
  });

  test('damaged files are refused, not guessed', () {
    final bytes = _video();
    expect(readMp4Video(Uint8List(0)), isNull);
    expect(readMp4Video(Uint8List.fromList(List.filled(64, 7))), isNull);
    for (var length = 0; length < bytes.length; length += 7) {
      expect(
        () => readMp4Video(Uint8List.sublistView(bytes, 0, length)),
        returnsNormally,
      );
    }
  });

  test('encoded pictures become a video without sound, index first', () {
    final bytes = _video();
    expect(_at(bytes, 'moov'), lessThan(_at(bytes, 'mdat')));
    expect(_firstPicture(bytes), _at(bytes, 'mdat') + 8);
    expect(bytes[_firstPicture(bytes)], 100);
    expect(_at(bytes, 'ctts'), -1);
    expect(_at(bytes, 'soun'), -1);
    final video = readMp4Video(bytes)!;
    expect((video.width, video.height), (320, 180));
    expect(video.frameTimes, [0, 40000, 80000]);
    expect(video.duration, 120000);
  });

  test('pictures an encoder reorders keep their times', () {
    final bytes = _video(order: const [0, 3, 1, 2]);
    expect(_at(bytes, 'ctts'), greaterThan(0));
    final video = readMp4Video(bytes)!;
    expect(video.frameTimes, [0, 40000, 80000, 120000]);
    expect(video.duration, 160000);
  });

  test('the index moves in front and still finds the pictures', () {
    final last = _indexLast(_video());
    expect(_at(last, 'mdat'), lessThan(_at(last, 'moov')));
    expect(last[_firstPicture(last)], 100);
    final first = mp4FastStart(last);
    expect(first, _video());
    // Nothing to do, or nothing that is understood: unchanged.
    expect(mp4FastStart(first), same(first));
    final noise = Uint8List.fromList(List.filled(40, 9));
    expect(mp4FastStart(noise), same(noise));
  });
}
