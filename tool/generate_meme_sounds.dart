// Writes the short sounds of the Meme-Party styles (#116) to
// `assets/sounds/meme/<style>_<sting>.wav`: three per style (a meme arrives,
// a rating comes in, a round is won). Everything is synthesized here, so the
// sounds are free of rights and can be rebuilt or changed in one place:
//
//   dart run tool/generate_meme_sounds.dart
//
// 22.05 kHz, mono, 16 bit; each file well under a second.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const int rate = 22050;

typedef Wave = double Function(double phase);

double sine(double phase) => math.sin(phase * 2 * math.pi);
double square(double phase) => phase % 1 < 0.5 ? 0.6 : -0.6;
double triangle(double phase) => 4 * ((phase % 1) - 0.5).abs() - 1;
double saw(double phase) => (2 * (phase % 1) - 1) * 0.7;

/// A sound as samples between -1 and 1.
class Clip {
  Clip(this.samples);
  Clip.silence(double seconds)
    : samples = Float64List((seconds * rate).round());

  final Float64List samples;

  /// This, then [other].
  Clip then(Clip other) => Clip(
    Float64List(samples.length + other.samples.length)
      ..setAll(0, samples)
      ..setAll(samples.length, other.samples),
  );

  /// This and [other] at once, [other] starting [after] seconds in.
  Clip mix(Clip other, {double after = 0}) {
    final offset = (after * rate).round();
    final out = Float64List(
      math.max(samples.length, offset + other.samples.length),
    )..setAll(0, samples);
    for (var i = 0; i < other.samples.length; i++) {
      out[offset + i] += other.samples[i];
    }
    return Clip(out);
  }

  Clip gain(double factor) =>
      Clip(Float64List.fromList([for (final s in samples) s * factor]));
}

/// A tone that glides from [from] to [to] Hz (the same without [to]) and
/// dies away; [decay] is how fast (higher is shorter).
Clip tone(
  double from,
  double seconds, {
  double? to,
  Wave wave = sine,
  double decay = 5,
  double wobble = 0,
}) {
  final count = (seconds * rate).round();
  final out = Float64List(count);
  var phase = 0.0;
  for (var i = 0; i < count; i++) {
    final t = i / count;
    final hz =
        (from + ((to ?? from) - from) * t) *
        (1 + wobble * math.sin(t * seconds * 2 * math.pi * 9));
    phase += hz / rate;
    out[i] = wave(phase) * _envelope(i, count, decay);
  }
  return Clip(out);
}

/// Noise that dies away; [soft] smooths it (0: hiss, towards 1: rumble).
Clip noise(double seconds, {double decay = 6, double soft = 0, int seed = 1}) {
  final random = math.Random(seed);
  final count = (seconds * rate).round();
  final out = Float64List(count);
  var last = 0.0;
  for (var i = 0; i < count; i++) {
    last = last * soft + (random.nextDouble() * 2 - 1) * (1 - soft);
    out[i] = last * _envelope(i, count, decay);
  }
  return Clip(out);
}

/// Noise that swells and fades: something rushes past.
Clip whoosh(double seconds, {int seed = 3}) {
  final clip = noise(seconds, decay: 0, soft: 0.85, seed: seed);
  final count = clip.samples.length;
  for (var i = 0; i < count; i++) {
    clip.samples[i] *= math.sin(i / count * math.pi) * 2.2;
  }
  return clip;
}

double _envelope(int i, int count, double decay) {
  final attack = math.min(1.0, i / (rate * 0.004));
  final release = math.min(1.0, (count - i) / (rate * 0.006));
  return attack * release * math.exp(-decay * i / count);
}

/// [notes] (Hz) one after the other, each [each] seconds, the last longer.
Clip arpeggio(
  List<double> notes,
  double each, {
  Wave wave = sine,
  double last = 0.3,
}) {
  var clip = Clip.silence(0);
  for (final (index, hz) in notes.indexed) {
    final end = index == notes.length - 1;
    clip = clip.then(
      tone(hz, end ? last : each, wave: wave, decay: end ? 4 : 3),
    );
  }
  return clip;
}

/// [notes] (Hz) at once.
Clip chord(List<double> notes, double seconds, {Wave wave = sine}) {
  var clip = Clip.silence(seconds);
  for (final hz in notes) {
    clip = clip.mix(tone(hz, seconds, wave: wave, decay: 4));
  }
  return clip.gain(1 / notes.length);
}

Clip click({int seed = 5}) =>
    noise(0.014, decay: 3, seed: seed).mix(tone(2100, 0.012, decay: 3));

/// arrive, vote, win of every style. The names are those of `LookStyle`.
final Map<String, List<Clip>> styles = {
  'circus': [
    // A drum roll that ends on a cymbal crash.
    noise(0.28, decay: 1.5, soft: 0.6, seed: 21)
        .gain(0.5)
        .mix(noise(0.18, decay: 5, soft: 0.1, seed: 22), after: 0.26),
    tone(784, 0.06, wave: triangle, decay: 4).then(tone(1047, 0.1, decay: 5)),
    // Ta-daa: the fanfare of the ring master.
    arpeggio([392, 523, 659], 0.08, wave: saw)
        .then(chord([523, 659, 784, 1047], 0.6, wave: saw).gain(0.8)),
  ],
  'stickers': [
    // A print slapped on the wall.
    noise(0.07, decay: 7, soft: 0.5).mix(tone(130, 0.11, to: 70, decay: 6)),
    tone(520, 0.07, to: 940, decay: 4),
    arpeggio([523, 659, 784, 1047], 0.085, wave: triangle),
  ],
  'chat': [
    tone(660, 0.07, decay: 3).then(tone(880, 0.12, decay: 5)),
    tone(1320, 0.05, decay: 5),
    arpeggio([784, 988, 1175, 1568], 0.08),
  ],
  'arcade': [
    tone(190, 0.13, to: 820, wave: square, decay: 2),
    tone(
      988,
      0.04,
      wave: square,
      decay: 1,
    ).then(tone(1319, 0.07, wave: square, decay: 3)),
    arpeggio([523, 659, 784, 1047, 1319], 0.06, wave: square, last: 0.26),
  ],
  'desktop': [
    chord([523, 784], 0.28),
    tone(1000, 0.02, wave: square, decay: 2),
    arpeggio([392, 523, 659], 0.09).then(chord([523, 659, 784], 0.4)),
  ],
  'gallery': [
    tone(440, 0.2, decay: 5).gain(0.6),
    tone(660, 0.09, decay: 5).gain(0.6),
    tone(523, 0.12, decay: 3).then(tone(784, 0.32, decay: 5)).gain(0.6),
  ],
  'newspaper': [
    // The spinning headline, then it lands.
    whoosh(0.32).gain(0.7).mix(click(), after: 0.3),
    click(),
    click()
        .then(Clip.silence(0.05))
        .then(click(seed: 6))
        .then(Clip.silence(0.05))
        .then(chord([1760, 2637], 0.55)),
  ],
  'comic': [
    // Pow.
    tone(230, 0.16, to: 55, decay: 4).mix(noise(0.05, decay: 5, soft: 0.3)),
    tone(300, 0.07, to: 620, decay: 2).then(tone(620, 0.1, to: 400, decay: 4)),
    arpeggio([392, 523, 659, 784], 0.09, wave: saw, last: 0.34),
  ],
  'polaroid': [
    // The shutter, then the motor pushes the picture out.
    click()
        .then(Clip.silence(0.04))
        .then(noise(0.02, decay: 3, seed: 8))
        .then(tone(120, 0.3, to: 185, wave: saw, decay: 1.5).gain(0.35)),
    click(seed: 9),
    // The flash charges and fires.
    tone(
      1900,
      0.24,
      to: 5600,
      decay: 0.5,
    ).gain(0.25).then(noise(0.03, decay: 4)).then(chord([1047, 1319], 0.4)),
  ],
  'vhs': [
    noise(
      0.2,
      decay: 2,
      soft: 0.2,
      seed: 11,
    ).gain(0.6).mix(tone(60, 0.2, wave: saw, decay: 1).gain(0.5)),
    noise(0.07, decay: 3, soft: 0.1, seed: 12).gain(0.6),
    chord(
      [220, 277, 330],
      0.75,
      wave: triangle,
    ).mix(tone(440, 0.75, wave: triangle, decay: 3, wobble: 0.012).gain(0.4)),
  ],
};

const List<String> stings = ['arrive', 'vote', 'win'];

Uint8List wav(Clip clip) {
  // Leave headroom and never clip, however a recipe adds up.
  final peak = clip.samples.fold<double>(0, (m, s) => math.max(m, s.abs()));
  final scale = peak == 0 ? 0.0 : 0.8 / peak;
  final data = ByteData(44 + clip.samples.length * 2);
  void text(int at, String value) {
    for (var i = 0; i < value.length; i++) {
      data.setUint8(at + i, value.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + clip.samples.length * 2, Endian.little);
  text(8, 'WAVEfmt ');
  data
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, clip.samples.length * 2, Endian.little);
  for (final (index, sample) in clip.samples.indexed) {
    data.setInt16(
      44 + index * 2,
      (sample * scale * 32767).round().clamp(-32768, 32767),
      Endian.little,
    );
  }
  return data.buffer.asUint8List();
}

void main() {
  final folder = Directory('assets/sounds/meme')..createSync(recursive: true);
  var bytes = 0;
  for (final MapEntry(key: style, value: clips) in styles.entries) {
    for (final (index, clip) in clips.indexed) {
      final file = File('${folder.path}/${style}_${stings[index]}.wav')
        ..writeAsBytesSync(wav(clip));
      bytes += file.lengthSync();
    }
  }
  stdout.writeln(
    'Wrote ${styles.length * stings.length} sounds, ${bytes ~/ 1024} KiB.',
  );
}
