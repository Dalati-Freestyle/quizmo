import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Older touches belong to something else than the press that asks.
const _longestMillis = 500.0;

double? _touchedAt;
bool _installed = false;

/// Notes every touch before Flutter sees it. With the screen reader support on,
/// Flutter holds a touch on a button back until the finger lifts, at most
/// 200 ms, to tell it from a click; a buzzer must not lose that time.
void initializeTouchAge() {
  if (_installed) return;
  _installed = true;
  web.window.addEventListener(
    'pointerdown',
    ((web.Event event) {
      _touchedAt = event.timeStamp.toDouble();
    }).toJS,
    true.toJS,
  );
  // A press of a key is no touch.
  web.window.addEventListener(
    'keydown',
    ((web.Event _) {
      _touchedAt = null;
    }).toJS,
    true.toJS,
  );
}

/// Microseconds since the last touch, or 0 without a recent one. Every touch
/// counts for one press only.
int takeTouchAgeMicros() {
  final touchedAt = _touchedAt;
  _touchedAt = null;
  if (touchedAt == null) return 0;
  final age = web.window.performance.now() - touchedAt;
  return age > 0 && age <= _longestMillis ? (age * 1000).round() : 0;
}
