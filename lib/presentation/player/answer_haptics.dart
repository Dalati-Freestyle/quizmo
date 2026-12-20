/// Lets a player feel what happened to an answer (logged in, right, wrong).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/models/vibration_strength.dart';
import '../settings/vibration_settings.dart';

export '../../core/models/vibration_strength.dart' show VibrationCue;

/// Vibrates once with [cue] when it is shown, in the strength the player
/// chose ("Aus" stays silent). An extra to what [child] shows: devices that
/// cannot vibrate, or refuse to, show nothing about it.
///
/// The same [id] never vibrates twice in one app run, also not after a
/// reconnect or when the page is built again.
class HapticCue extends StatefulWidget {
  const HapticCue({
    required this.cue,
    required this.id,
    required this.child,
    super.key,
  });

  /// What to signal; `null` while there is nothing to feel.
  final VibrationCue? cue;

  /// Names the event, for example player, question, round and kind.
  final String id;

  final Widget child;

  /// Events that already vibrated in this app run.
  static final _felt = <String>{};

  /// Forgets every signalled event (tests).
  @visibleForTesting
  static void reset() => _felt.clear();

  @override
  State<HapticCue> createState() => _HapticCueState();
}

class _HapticCueState extends State<HapticCue> {
  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(HapticCue oldWidget) {
    super.didUpdateWidget(oldWidget);
    _check();
  }

  void _check() {
    final cue = widget.cue;
    if (cue == null || !HapticCue._felt.add(widget.id)) return;
    unawaited(VibrationSettings.instance.cue(cue));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
