import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

import '../diagnostics/device_diagnostics.dart';
import 'sound_output_base.dart';

SoundOutput createSoundOutput() => _WebSoundOutput();

/// Web Audio instead of audio elements: one gesture anywhere on the page
/// releases every later sound (Safari asks for one per audio element).
class _WebSoundOutput implements SoundOutput {
  _WebSoundOutput() {
    _open();
  }

  /// One per page: browsers allow only a few, and the release holds for it.
  static web.AudioContext? _context;
  static final _locked = ValueNotifier<bool>(false);
  static final _sounds = <String, Future<web.AudioBuffer?>>{};

  @override
  ValueListenable<bool> get locked => _locked;

  static void _open() {
    if (_context != null) return;
    try {
      final context = _context = web.AudioContext();
      void update() => _locked.value = context.state != 'running';
      context.onstatechange = ((web.Event _) => update()).toJS;
      // Kept for good: a phone suspends the sound again in the background.
      final release = ((web.Event _) {
        if (context.state == 'running') return;
        try {
          unawaited(
            context.resume().toDart.then((_) => update(), onError: (_) {}),
          );
        } on Object {
          /* Stays silent. */
        }
      }).toJS;
      for (final type in const ['pointerup', 'touchend', 'click', 'keydown']) {
        web.window.addEventListener(type, release, true.toJS);
      }
      // A page that was touched before may start by itself.
      unawaited(context.resume().toDart.then((_) => update(), onError: (_) {}));
      update();
    } on Object {
      // No Web Audio: silent, and nothing a click could change.
      _context = null;
      _locked.value = false;
    }
  }

  static Future<web.AudioBuffer?> _load(
    web.AudioContext context,
    String asset,
  ) async {
    try {
      final data = await rootBundle.load(asset);
      // Decoding takes the buffer over, so it gets a copy.
      final bytes = Uint8List.fromList(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      return await context.decodeAudioData(bytes.buffer.toJS).toDart;
    } on Object catch (error) {
      logMediaProblem('Sound', error);
      unawaited(_sounds.remove(asset));
      return null;
    }
  }

  @override
  Future<void> play(String asset, double volume) async {
    final context = _context;
    if (context == null) return;
    try {
      final buffer = await (_sounds[asset] ??= _load(context, asset));
      // While suspended, sounds would pile up and all start at the release.
      if (buffer == null || context.state != 'running') return;
      final gain = context.createGain()..gain.value = volume.clamp(0.0, 1.0);
      gain.connect(context.destination);
      context.createBufferSource()
        ..buffer = buffer
        ..connect(gain)
        ..start();
    } on Object catch (error) {
      logMediaProblem('Sound', error);
    }
  }

  @override
  Future<void> dispose() async {}
}
