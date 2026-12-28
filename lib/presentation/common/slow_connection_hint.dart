/// "This takes unusually long" (#132): after [delay] of trying to reach the
/// host, the player learns what to check while the attempt goes on. A first
/// connection is given up later by the session (see
/// `PlayerSessionCubit.connectAttemptLimit`), a known one keeps trying.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import 'quizmo_theme.dart';

class SlowConnectionHint extends StatefulWidget {
  const SlowConnectionHint({
    required this.trying,
    this.address,
    this.delay = defaultDelay,
    super.key,
  });

  /// Whether the device is trying to reach the host right now.
  final bool trying;

  /// The address it tries, shown so a typo can be spotted.
  final Uri? address;

  final Duration delay;

  /// When the hint shows by default.
  static const defaultDelay = Duration(seconds: 8);

  @override
  State<SlowConnectionHint> createState() => _SlowConnectionHintState();
}

class _SlowConnectionHintState extends State<SlowConnectionHint> {
  Timer? _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(SlowConnectionHint old) {
    super.didUpdateWidget(old);
    if (old.trying != widget.trying) _sync();
  }

  void _sync() {
    _timer?.cancel();
    _timer = null;
    _slow = false;
    if (widget.trying) {
      _timer = Timer(widget.delay, () {
        if (mounted) setState(() => _slow = true);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_slow || !widget.trying) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = QuizmoColors.of(context);
    final address = widget.address;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          QuizmoSpace.lg,
          0,
          QuizmoSpace.lg,
          QuizmoSpace.sm,
        ),
        child: Card(
          key: const ValueKey('slow-connection-hint'),
          color: colors.warningContainer,
          child: Padding(
            padding: const EdgeInsets.all(QuizmoSpace.md),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: colors.onWarningContainer),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.hourglass_bottom,
                        color: colors.onWarningContainer,
                      ),
                      const SizedBox(width: QuizmoSpace.sm),
                      Expanded(
                        child: Text(
                          context.tr(
                            'Die Verbindung dauert ungewöhnlich lange.',
                          ),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: colors.onWarningContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: QuizmoSpace.sm),
                  if (address != null)
                    Text(
                      context.tr('Adresse: {0}', [address.toString()]),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  for (final tip in const [
                    'Stimmt die Adresse genau (auch die Zahl nach dem Doppelpunkt)?',
                    'Ist dein Gerät im selben WLAN wie der Host (nicht im Gäste- oder Mobilnetz)?',
                    'Ein VPN oder eine Firewall kann die Verbindung blockieren.',
                    'Der Host zeigt weitere Adressen: Probiere eine andere oder scanne den QR-Code.',
                  ])
                    Padding(
                      padding: const EdgeInsets.only(top: QuizmoSpace.xs),
                      child: Text('• ${context.tr(tip)}'),
                    ),
                  const SizedBox(height: QuizmoSpace.sm),
                  Text(
                    context.tr('Der Versuch läuft weiter.'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onWarningContainer,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
