/// The host clock as estimated on this device, for views that follow the
/// host time between snapshots (step by step picture reveal, #100).
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/models/models.dart';

/// Provides the estimated host clock to the views below.
class HostClock extends InheritedWidget {
  const HostClock({required this.nowMicros, required super.child, super.key});

  /// The host clock in microseconds (local time corrected by the clock
  /// synchronisation, or the engine's own clock on the host).
  final int Function() nowMicros;

  static int Function()? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HostClock>()?.nowMicros;

  @override
  bool updateShouldNotify(HostClock oldWidget) =>
      oldWidget.nowMicros != nowMicros;
}

/// The picture of a step by step reveal at the current host time: a hidden
/// stage of [round] or, once the reveal is over, the original. Rebuilds
/// [builder] whenever the stage changes.
class PictureRevealBuilder extends StatefulWidget {
  const PictureRevealBuilder({
    required this.round,
    required this.builder,
    super.key,
  });

  final RoundState round;
  final Widget Function(BuildContext context, ImageAttachment? picture) builder;

  @override
  State<PictureRevealBuilder> createState() => _PictureRevealBuilderState();
}

class _PictureRevealBuilderState extends State<PictureRevealBuilder> {
  Timer? _ticker;
  int? _stage;

  int _now() =>
      HostClock.maybeOf(context)?.call() ??
      // Without a clock the stage follows the snapshots only.
      widget.round.timerStartedAtHostMicros ??
      0;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final stage = widget.round.revealStageAt(_now());
      if (stage != _stage && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final round = widget.round;
    final question = round.question;
    final original = question?.ownPicture;
    final reveal = question?.pictureReveal;
    // A moment late, so that the host already serves what is shown.
    final stage = _stage = round.revealStageAt(_now() - 400000);
    if (original == null ||
        reveal == null ||
        stage == null ||
        stage >= reveal.steps ||
        stage >= round.revealStages.length) {
      return widget.builder(context, original);
    }
    return widget.builder(
      context,
      ImageAttachment(
        asset: round.revealStages[stage],
        zoom: false,
        caption: original.caption,
        hideDetails: true,
      ),
    );
  }
}
