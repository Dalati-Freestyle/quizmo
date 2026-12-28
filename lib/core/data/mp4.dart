/// The few parts of the MP4 container the video export of memes needs: what
/// a template contains (size, turn, frame times), putting the index in front
/// of the pictures, and writing the H.264 pictures a browser encoded.
/// Pure Dart; pictures are never decoded or encoded here.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// What [readMp4Video] knows about a video: its size as shown (upright), the
/// clockwise turn a player applies (0, 90, 180 or 270), when every frame
/// appears in microseconds from the first one (empty for files that do not
/// list their frames) and the length in microseconds (0: unknown).
typedef Mp4Video = ({
  int width,
  int height,
  int rotation,
  List<int> frameTimes,
  int duration,
});

/// A box of the file: where it starts, and start and end of its content.
typedef _Box = ({String name, int at, int start, int end});

List<_Box> _boxes(ByteData data, int from, int to) {
  final boxes = <_Box>[];
  var at = from;
  while (at + 8 <= to) {
    var size = data.getUint32(at);
    var header = 8;
    if (size == 1) {
      if (at + 16 > to) break;
      // Browsers have no 64 bit integers; media are far smaller anyway.
      size = data.getUint32(at + 8) * 0x100000000 + data.getUint32(at + 12);
      header = 16;
    } else if (size == 0) {
      size = to - at;
    }
    if (size < header || at + size > to) break;
    boxes.add((
      name: String.fromCharCodes([
        for (var i = 4; i < 8; i++) data.getUint8(at + i),
      ]),
      at: at,
      start: at + header,
      end: at + size,
    ));
    at += size;
  }
  return boxes;
}

_Box? _child(ByteData data, _Box? parent, String name) => parent == null
    ? null
    : _boxes(
        data,
        parent.start,
        parent.end,
      ).where((box) => box.name == name).firstOrNull;

/// Reads the first video track of [bytes]; `null` when there is none or the
/// file is damaged.
Mp4Video? readMp4Video(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  try {
    final moov = _boxes(
      data,
      0,
      bytes.length,
    ).where((box) => box.name == 'moov').firstOrNull;
    if (moov == null) return null;
    for (final trak in _boxes(data, moov.start, moov.end)) {
      if (trak.name != 'trak') continue;
      final mdia = _child(data, trak, 'mdia');
      final hdlr = _child(data, mdia, 'hdlr');
      // "vide"
      if (hdlr == null || data.getUint32(hdlr.start + 8) != 0x76696465) {
        continue;
      }
      return _videoTrack(data, trak, mdia!);
    }
  } on RangeError {
    // A cut off file.
  }
  return null;
}

Mp4Video? _videoTrack(ByteData data, _Box trak, _Box mdia) {
  final tkhd = _child(data, trak, 'tkhd');
  final mdhd = _child(data, mdia, 'mdhd');
  final stbl = _child(data, _child(data, mdia, 'minf'), 'stbl');
  final stsd = _child(data, stbl, 'stsd');
  if (tkhd == null || mdhd == null || stsd == null) return null;

  final matrix = tkhd.start + (data.getUint8(tkhd.start) == 1 ? 52 : 40);
  final (a, b) = (data.getInt32(matrix), data.getInt32(matrix + 4));
  final rotation = a == 0 && b != 0
      ? (b > 0 ? 90 : 270)
      : a < 0
      ? 180
      : 0;
  // The stored pixels, unless a player stretches them visibly (pixels that
  // are not square).
  var width = data.getUint16(stsd.start + 40);
  var height = data.getUint16(stsd.start + 42);
  final shownWidth = data.getUint32(matrix + 36) / 65536;
  final shownHeight = data.getUint32(matrix + 40) / 65536;
  if (shownWidth >= 1 && shownHeight >= 1) {
    if (width == 0 || height == 0) {
      width = shownWidth.round();
      height = shownHeight.round();
    }
    final stretch = (shownWidth / shownHeight) / (width / height);
    if ((stretch - 1).abs() > 0.02) width = (width * stretch).round();
  }
  if (width <= 0 || height <= 0) return null;

  final long = data.getUint8(mdhd.start) == 1;
  final timescale = data.getUint32(mdhd.start + (long ? 20 : 12));
  final length = long
      ? data.getUint32(mdhd.start + 24) * 0x100000000 +
            data.getUint32(mdhd.start + 28)
      : data.getUint32(mdhd.start + 16);
  if (timescale == 0) return null;
  int micros(int ticks) => (ticks * 1000000 / timescale).round();

  final times = <int>[];
  if (_child(data, stbl, 'stts') case final stts?) {
    var time = 0;
    final entries = data.getUint32(stts.start + 4);
    for (var i = 0; i < entries; i++) {
      final count = data.getUint32(stts.start + 8 + i * 8);
      final delta = data.getUint32(stts.start + 12 + i * 8);
      // A damaged table must not fill the memory.
      if (times.length + count > 1000000) return null;
      for (var j = 0; j < count; j++) {
        times.add(time);
        time += delta;
      }
    }
  }
  if (_child(data, stbl, 'ctts') case final ctts?) {
    var sample = 0;
    final entries = data.getUint32(ctts.start + 4);
    for (var i = 0; i < entries; i++) {
      final count = data.getUint32(ctts.start + 8 + i * 8);
      final offset = data.getInt32(ctts.start + 12 + i * 8);
      for (var j = 0; j < count && sample < times.length; j++) {
        times[sample++] += offset;
      }
    }
  }
  times.sort();
  final upright = rotation == 0 || rotation == 180;
  return (
    width: upright ? width : height,
    height: upright ? height : width,
    rotation: rotation,
    frameTimes: [for (final time in times) micros(time - times.first)],
    duration: micros(length),
  );
}

/// [mp4] with its index (`moov`) in front of the pictures, so players and
/// messengers start at once. Unchanged when it already is there, or when the
/// file is not understood.
Uint8List mp4FastStart(Uint8List mp4) {
  final data = ByteData.sublistView(mp4);
  final boxes = _boxes(data, 0, mp4.length);
  final moov = boxes.where((box) => box.name == 'moov').firstOrNull;
  final mdat = boxes.where((box) => box.name == 'mdat').firstOrNull;
  if (moov == null || mdat == null || moov.at < mdat.at) return mp4;
  final size = moov.end - moov.at;
  final index = Uint8List.fromList(
    Uint8List.sublistView(mp4, moov.at, moov.end),
  );
  final view = ByteData.sublistView(index);
  // Pictures between the new and the old place of the index move back.
  int moved(int offset) =>
      offset >= mdat.at && offset < moov.at ? offset + size : offset;
  for (final trak in _boxes(view, moov.start - moov.at, size)) {
    if (trak.name != 'trak') continue;
    final stbl = _child(
      view,
      _child(view, _child(view, trak, 'mdia'), 'minf'),
      'stbl',
    );
    if (_child(view, stbl, 'stco') case final stco?) {
      final count = view.getUint32(stco.start + 4);
      for (var i = 0; i < count; i++) {
        final at = stco.start + 8 + i * 4;
        view.setUint32(at, moved(view.getUint32(at)));
      }
    }
    if (_child(view, stbl, 'co64') case final co64?) {
      final count = view.getUint32(co64.start + 4);
      for (var i = 0; i < count; i++) {
        final at = co64.start + 8 + i * 8;
        final offset = moved(
          view.getUint32(at) * 0x100000000 + view.getUint32(at + 4),
        );
        view
          ..setUint32(at, offset ~/ 0x100000000)
          ..setUint32(at + 4, offset % 0x100000000);
      }
    }
  }
  return (BytesBuilder(copy: false)
        ..add(Uint8List.sublistView(mp4, 0, mdat.at))
        ..add(index)
        ..add(Uint8List.sublistView(mp4, mdat.at, moov.at))
        ..add(Uint8List.sublistView(mp4, moov.end)))
      .takeBytes();
}

/// One encoded picture: its H.264 data (length prefixed), when it is shown
/// and for how long (microseconds), and whether it stands on its own.
typedef Mp4Picture = ({Uint8List data, int time, int duration, bool key});

/// [pictures] (at least one, in the order they were encoded) as an MP4
/// without sound, the index in front. [avcConfig] is the `avcC` record of
/// the encoder.
Uint8List writeMp4({
  required List<Mp4Picture> pictures,
  required Uint8List avcConfig,
  required int width,
  required int height,
}) {
  const timescale = 90000;
  int ticks(int micros) => (micros * timescale / 1000000).round();

  // Pictures are decoded in file order at the sorted times; where an encoder
  // reorders them the difference goes into `ctts`.
  final first = pictures.map((picture) => picture.time).reduce(math.min);
  final shown = [for (final p in pictures) ticks(p.time - first)];
  final decoded = [...shown]..sort();
  final last = pictures.reduce((a, b) => a.time >= b.time ? a : b);
  final length = math.max(
    decoded.last + 1,
    ticks(last.time - first + last.duration),
  );
  final durations = [
    for (var i = 0; i < decoded.length; i++)
      (i + 1 < decoded.length ? decoded[i + 1] : length) - decoded[i],
  ];
  final offsets = [
    for (var i = 0; i < shown.length; i++) shown[i] - decoded[i],
  ];
  final reordered = offsets.any((offset) => offset != 0);

  const unity = [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000];
  Uint8List moov(int offset) => _box('moov', [
    _full('mvhd', 0, 0, [
      _u32([0, 0, timescale, length, 0x10000]),
      _u16([0x100, 0]),
      _u32([0, 0, ...unity, 0, 0, 0, 0, 0, 0, 2]),
    ]),
    _box('trak', [
      _full('tkhd', 0, 3, [
        _u32([0, 0, 1, 0, length, 0, 0]),
        _u16([0, 0, 0, 0]),
        _u32([...unity, width << 16, height << 16]),
      ]),
      _box('mdia', [
        _full('mdhd', 0, 0, [
          _u32([0, 0, timescale, length]),
          _u16([0x55C4, 0]), // language "und"
        ]),
        _full('hdlr', 0, 0, [
          _u32([0]),
          latin1.encode('vide'),
          _u32([0, 0, 0]),
          latin1.encode('VideoHandler\x00'),
        ]),
        _box('minf', [
          _full('vmhd', 0, 1, [
            _u16([0, 0, 0, 0]),
          ]),
          _box('dinf', [
            _full('dref', 0, 0, [
              _u32([1]),
              _full('url ', 0, 1, const []),
            ]),
          ]),
          _box('stbl', [
            _full('stsd', 0, 0, [
              _u32([1]),
              _box('avc1', [
                _u16([0, 0, 0, 1, 0, 0]),
                _u32([0, 0, 0]),
                _u16([width, height]),
                _u32([0x480000, 0x480000, 0]),
                _u16([1]),
                Uint8List(32),
                _u16([24, 0xFFFF]),
                _box('avcC', [avcConfig]),
              ]),
            ]),
            _full('stts', 0, 0, [_runs(durations)]),
            if (reordered) _full('ctts', 1, 0, [_runs(offsets)]),
            _full('stss', 0, 0, [
              _list([
                for (final (index, picture) in pictures.indexed)
                  if (picture.key) index + 1,
              ]),
            ]),
            _full('stsc', 0, 0, [
              _u32([1, 1, pictures.length, 1]),
            ]),
            _full('stsz', 0, 0, [
              _u32([0]),
              _list([for (final picture in pictures) picture.data.length]),
            ]),
            _full('stco', 0, 0, [
              _list([offset]),
            ]),
          ]),
        ]),
      ]),
    ]),
  ]);

  final ftyp = _box('ftyp', [
    latin1.encode('isom'),
    _u32([0x200]),
    latin1.encode('isomiso2avc1mp41'),
  ]);
  final offset = ftyp.length + moov(0).length + 8;
  return (BytesBuilder(copy: false)
        ..add(ftyp)
        ..add(moov(offset))
        ..add(_box('mdat', [for (final picture in pictures) picture.data])))
      .takeBytes();
}

Uint8List _box(String name, List<List<int>> content) {
  final size = content.fold(8, (sum, part) => sum + part.length);
  final out = BytesBuilder(copy: false)
    ..add(_u32([size]))
    ..add(latin1.encode(name));
  content.forEach(out.add);
  return out.takeBytes();
}

Uint8List _full(String name, int version, int flags, List<List<int>> content) =>
    _box(name, [
      _u32([version << 24 | flags]),
      ...content,
    ]);

Uint8List _u32(List<int> values) {
  final data = ByteData(values.length * 4);
  for (final (index, value) in values.indexed) {
    data.setUint32(index * 4, value);
  }
  return data.buffer.asUint8List();
}

Uint8List _u16(List<int> values) {
  final data = ByteData(values.length * 2);
  for (final (index, value) in values.indexed) {
    data.setUint16(index * 2, value);
  }
  return data.buffer.asUint8List();
}

/// A table with its number of entries in front.
Uint8List _list(List<int> values) => _u32([values.length, ...values]);

/// [values] as a table of (how often, value).
Uint8List _runs(List<int> values) {
  final runs = <int>[];
  for (final value in values) {
    if (runs.isNotEmpty && runs.last == value) {
      runs[runs.length - 2]++;
    } else {
      runs
        ..add(1)
        ..add(value);
    }
  }
  return _u32([runs.length ~/ 2, ...runs]);
}
