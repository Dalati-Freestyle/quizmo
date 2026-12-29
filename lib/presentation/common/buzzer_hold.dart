/// Follows the shared release of a buzzer (#231) on this device's clock.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/models/models.dart';
import '../../core/sync/clock.dart';
import 'host_clock.dart';

/// Builds [builder] with whether the buzzer of [round] is still held, and
/// again at the instant it opens.
class BuzzerHoldBuilder extends StatefulWidget {
  /// Creates the builder.
  const BuzzerHoldBuilder({
    required this.round,
    required this.builder,
    super.key,
  });

  final RoundState round;
  final Widget Function(BuildContext context, bool held) builder;

  @override
  State<BuzzerHoldBuilder> createState() => _BuzzerHoldBuilderState();
}

class _BuzzerHoldBuilderState extends State<BuzzerHoldBuilder> {
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = HostClock.maybeOf(context)?.call() ?? steadyNowMicros();
    final held = widget.round.buzzerHeldAt(now);
    _timer?.cancel();
    if (held) {
      if (widget.round.release?.opensAtMicros case final opensAt?) {
        // A preview may stand still: then look again after a moment.
        _timer = Timer(
          Duration(microseconds: math.max(1000, opensAt - now)),
          () {
            if (mounted) setState(() {});
          },
        );
      }
    }
    return widget.builder(context, held);
  }
}
