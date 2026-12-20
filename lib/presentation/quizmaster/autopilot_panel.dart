/// Host switch of the autopilot (#103), part of the live round section, so
/// dashboard and preview share it.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

class AutopilotPanel extends StatefulWidget {
  const AutopilotPanel({required this.engine, super.key});

  final QuizEngineBloc engine;

  @override
  State<AutopilotPanel> createState() => _AutopilotPanelState();
}

class _AutopilotPanelState extends State<AutopilotPanel> {
  StreamSubscription<void>? _changes;
  Timer? _ticker;

  Autopilot get _autopilot => widget.engine.autopilot;

  @override
  void initState() {
    super.initState();
    _changes = _autopilot.changes.listen((_) {
      if (mounted) setState(() {});
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _autopilot.enabled) setState(() {});
    });
  }

  @override
  void dispose() {
    _changes?.cancel();
    _ticker?.cancel();
    super.dispose();
  }

  Widget _seconds(
    String label,
    Duration value,
    void Function(Duration) onChanged,
  ) => Row(
    children: [
      SizedBox(width: 220, child: Text(context.tr(label, [value.inSeconds]))),
      Expanded(
        child: Slider(
          value: value.inSeconds.toDouble().clamp(2, 120),
          min: 2,
          max: 120,
          divisions: 59,
          onChanged: (seconds) => onChanged(Duration(seconds: seconds.round())),
        ),
      ),
    ],
  );

  void _settings(AutopilotSettings settings) {
    setState(() => _autopilot.settings = settings);
    if (_autopilot.enabled) _autopilot.start(settings);
  }

  @override
  Widget build(BuildContext context) {
    final autopilot = _autopilot;
    final settings = autopilot.settings;
    final planned = autopilot.planned;
    final due = autopilot.dueMicros;
    final seconds = due == null
        ? null
        : ((due - widget.engine.hostNowMicros) / 1000000).ceil().clamp(0, 9999);
    return Padding(
      padding: const EdgeInsets.only(top: QuizmoSpace.sm),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          key: const ValueKey('autopilot'),
          // A card of its own below the panel: same surface, same inset.
          tilePadding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.lg),
          childrenPadding: const EdgeInsets.fromLTRB(
            QuizmoSpace.lg,
            0,
            QuizmoSpace.lg,
            QuizmoSpace.lg,
          ),
          shape: const Border(),
          collapsedShape: const Border(),
          leading: Icon(
            autopilot.enabled ? Icons.smart_toy : Icons.smart_toy_outlined,
          ),
          title: Text(context.tr('Autopilot')),
          subtitle: Text(
            !autopilot.enabled
                ? context.tr('Aus: Du steuerst das Quiz.')
                : planned == null
                ? context.tr('An · wartet (z. B. auf das Zeitlimit oder dich)')
                : context.tr('An · {0} in {1} s', [
                    context.tr(planned.label),
                    seconds,
                  ]),
          ),
          children: [
            SwitchListTile(
              key: const ValueKey('autopilot-switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                context.tr('Quiz ohne Spielleitung weiterlaufen lassen'),
              ),
              subtitle: Text(
                context.tr(
                  'Startet, schließt, löst auf und schaltet weiter. Fragen, die du bewerten musst (Buzzer, Freitext von Hand, mündlich), werden übersprungen. Du kannst jederzeit eingreifen.',
                ),
              ),
              value: autopilot.enabled,
              onChanged: (on) =>
                  setState(() => on ? autopilot.start() : autopilot.stop()),
            ),
            _seconds(
              'Pause vor der Frage: {0} s',
              settings.pauseBeforeQuestion,
              (value) => _settings(
                AutopilotSettings(
                  pauseBeforeQuestion: value,
                  pauseAfterReveal: settings.pauseAfterReveal,
                  openAnswerTime: settings.openAnswerTime,
                  bettingTime: settings.bettingTime,
                ),
              ),
            ),
            _seconds(
              'Lösung zeigen: {0} s',
              settings.pauseAfterReveal,
              (value) => _settings(
                AutopilotSettings(
                  pauseBeforeQuestion: settings.pauseBeforeQuestion,
                  pauseAfterReveal: value,
                  openAnswerTime: settings.openAnswerTime,
                  bettingTime: settings.bettingTime,
                ),
              ),
            ),
            _seconds(
              'Antwortzeit ohne Zeitlimit: {0} s',
              settings.openAnswerTime,
              (value) => _settings(
                AutopilotSettings(
                  pauseBeforeQuestion: settings.pauseBeforeQuestion,
                  pauseAfterReveal: settings.pauseAfterReveal,
                  openAnswerTime: value,
                  bettingTime: settings.bettingTime,
                ),
              ),
            ),
            if (widget.engine.state.game.poker != null)
              _seconds(
                'Setzen (Pokerchips): {0} s',
                settings.bettingTime,
                (value) => _settings(
                  AutopilotSettings(
                    pauseBeforeQuestion: settings.pauseBeforeQuestion,
                    pauseAfterReveal: settings.pauseAfterReveal,
                    openAnswerTime: settings.openAnswerTime,
                    bettingTime: value,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
