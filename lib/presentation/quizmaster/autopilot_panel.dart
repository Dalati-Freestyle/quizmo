/// Host switch of the autopilot (#103), part of the live round section, so
/// dashboard and preview share it.
library;

import 'dart:async';

import 'package:flutter/services.dart';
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

  void _settings(AutopilotSettings settings) {
    setState(() => _autopilot.settings = settings);
    if (_autopilot.enabled) _autopilot.start(settings);
  }

  /// What the autopilot waits for while it has nothing planned.
  String _waiting(BuildContext context) {
    final game = widget.engine.state.game;
    return switch (autopilotWaitsFor(game)) {
      null => context.tr('An · wartet (z. B. auf das Zeitlimit oder dich)'),
      _ when game.players.isEmpty => context.tr('An · wartet auf Mitspieler'),
      final open => context.tr(
        'An · wartet, bis alle fertig sind (noch {0}). Wer nicht verbunden ist, zählt mit, bis du ihn entfernst.',
        [open],
      ),
    };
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
                ? _waiting(context)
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
            Text(
              context.tr(
                'Ohne Zeitlimit geht es weiter, sobald alle fertig sind, auch wer gerade nicht verbunden ist, bis du ihn entfernst. Diese Pausen gelten nur dort, wo es kein klares Ende gibt.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: QuizmoSpace.md),
            _PauseField(
              key: const ValueKey('autopilot-pause-before'),
              label: 'Pause vor der Frage und auf Folien',
              value: settings.pauseBeforeQuestion,
              onChanged: (pause) => _settings(
                _autopilot.settings.copyWith(pauseBeforeQuestion: pause),
              ),
            ),
            const SizedBox(height: QuizmoSpace.md),
            _PauseField(
              key: const ValueKey('autopilot-pause-after'),
              label: 'Lösung oder Rundenergebnis zeigen',
              value: settings.pauseAfterReveal,
              onChanged: (pause) => _settings(
                _autopilot.settings.copyWith(pauseAfterReveal: pause),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A pause in whole seconds. It applies when the host is done typing (enter or
/// leaving the field), never for the first digit of a longer number.
class _PauseField extends StatefulWidget {
  const _PauseField({
    required this.label,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String label;
  final Duration value;
  final ValueChanged<Duration> onChanged;

  @override
  State<_PauseField> createState() => _PauseFieldState();
}

class _PauseFieldState extends State<_PauseField> {
  late final _text = TextEditingController(text: '${widget.value.inSeconds}');
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _apply();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _apply() {
    final pause = AutopilotSettings.parsePause(_text.text);
    if (pause != null && pause != widget.value) widget.onChanged(pause);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    focusNode: _focus,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(4),
    ],
    decoration: InputDecoration(
      labelText: context.tr(widget.label),
      suffixText: context.tr('Sekunden'),
      errorText: AutopilotSettings.parsePause(_text.text) == null
          ? context.tr('Gib eine ganze Zahl von {0} bis {1} ein.', [
              AutopilotSettings.minimumPause.inSeconds,
              AutopilotSettings.maximumPause.inSeconds,
            ])
          : null,
    ),
    onChanged: (_) => setState(() {}),
    onSubmitted: (_) => _apply(),
    onTapOutside: (_) => _focus.unfocus(),
  );
}
