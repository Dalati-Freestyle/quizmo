/// Host setting: the waits around a buzzer (#236).
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/buzzer_timing.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'buzzer_timing_store.dart';

/// The numbers in the advanced settings, with a way back to the defaults.
class BuzzerTimingSettings extends StatefulWidget {
  /// Creates the fields.
  const BuzzerTimingSettings({super.key});

  @override
  State<BuzzerTimingSettings> createState() => _BuzzerTimingSettingsState();
}

class _BuzzerTimingSettingsState extends State<BuzzerTimingSettings> {
  final _fields = {
    for (final wait in BuzzerWait.values) wait: TextEditingController(),
  };
  bool _loaded = false;
  bool _failed = false;

  BuzzerTimingStore get _store => BuzzerTimingStore.instance;

  @override
  void initState() {
    super.initState();
    _store.load().then((_) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _show(_store.timing.value);
      });
    });
  }

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  void _show(BuzzerTiming timing) {
    for (final MapEntry(key: wait, value: field) in _fields.entries) {
      field.text = '${timing.millisOf(wait)}';
    }
  }

  Future<void> _save(BuzzerTiming timing) async {
    setState(() => _failed = false);
    if (timing == _store.timing.value) return;
    try {
      await _store.save(timing);
    } on Object {
      _failed = true;
    }
    if (mounted) setState(() {});
  }

  /// Every valid number counts at once; an invalid one keeps the last value.
  void _changed(BuzzerWait wait) {
    final millis = wait.parse(_fields[wait]!.text);
    unawaited(
      _save(
        millis == null
            ? _store.timing.value
            : _store.timing.value.copyWith(wait, millis),
      ),
    );
  }

  bool get _isDefault => _fields.entries.every(
    (entry) => entry.key.parse(entry.value.text) == entry.key.standard,
  );

  static String _label(BuzzerWait wait) => switch (wait) {
    BuzzerWait.grace => 'Warten nach dem ersten Druck',
    BuzzerWait.lead => 'Vorlauf vor der Freigabe',
    BuzzerWait.ready => 'Höchstens warten, bis alle bereit sind',
    BuzzerWait.expiry => 'Warten nach Ablauf der Zeit',
  };

  static String _help(BuzzerWait wait) => switch (wait) {
    BuzzerWait.grace => 'Länger: auch Geräte mit langsamer Verbindung zählen richtig. Kürzer: der Gewinner steht schneller fest.',
    BuzzerWait.lead => 'Länger: der Buzzer geht auch bei langsamer Verbindung überall gleichzeitig auf. Kürzer: es geht schneller los.',
    BuzzerWait.ready => 'Länger: langsame Geräte kommen noch mit. Kürzer: ein stummes Gerät hält das Spiel weniger auf.',
    BuzzerWait.expiry => 'Länger: knappe Antworten kommen sicher noch an. Kürzer: es geht schneller weiter.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.tr('Wartezeiten beim Buzzern'),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: QuizmoSpace.xs),
        Text(
          context.tr(
            'In Millisekunden, 1000 sind eine Sekunde. Die Standardwerte passen fast immer. Gilt ab dem nächsten Spiel, das dieses Gerät hostet, und in der Vorschau.',
          ),
        ),
        for (final MapEntry(key: wait, value: field) in _fields.entries) ...[
          const SizedBox(height: QuizmoSpace.md),
          TextField(
            key: ValueKey('settings-buzzer-${wait.name}'),
            controller: field,
            enabled: _loaded,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(5),
            ],
            decoration: InputDecoration(
              labelText: context.tr(_label(wait)),
              suffixText: 'ms',
              helperText:
                  '${context.tr(_help(wait))} ${context.tr('Standard: {0}', [wait.standard])}',
              helperMaxLines: 5,
              errorMaxLines: 3,
              errorText: _loaded && wait.parse(field.text) == null
                  ? context.tr('Gib eine ganze Zahl von {0} bis {1} ein.', [
                      wait.min,
                      wait.max,
                    ])
                  : null,
            ),
            onChanged: (_) => _changed(wait),
          ),
        ],
        const SizedBox(height: QuizmoSpace.md),
        OutlinedButton.icon(
          key: const ValueKey('settings-buzzer-reset'),
          onPressed: !_loaded || _isDefault
              ? null
              : () {
                  _show(BuzzerTiming());
                  unawaited(_save(BuzzerTiming()));
                },
          icon: const Icon(Icons.restart_alt),
          label: Text(context.tr('Auf Standard zurücksetzen')),
        ),
        if (_failed)
          Padding(
            padding: const EdgeInsets.only(top: QuizmoSpace.sm),
            child: Semantics(
              liveRegion: true,
              child: Text(
                context.tr('The setting could not be saved. Try again.'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ),
      ],
    );
  }
}
