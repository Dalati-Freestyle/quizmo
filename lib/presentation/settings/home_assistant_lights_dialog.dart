/// "Set up lights": choose lights and how lively they are; Quizmo writes the
/// automation into Home Assistant, so nobody has to build one there.
library;

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/models/models.dart';
import '../../core/net/home_assistant.dart';
import '../../core/net/home_assistant_lights.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// Reads the lights as soon as it opens; [config] needs an address and a token.
class HomeAssistantLightsDialog extends StatefulWidget {
  const HomeAssistantLightsDialog({
    required this.config,
    this.onStored,
    this.lights,
    this.sender,
    super.key,
  });

  final HomeAssistantConfig config;

  /// Called after every successful setup.
  final Future<void> Function()? onStored;

  /// Both for tests.
  final HomeAssistantLights? lights;
  final HomeAssistantSender? sender;

  @override
  State<HomeAssistantLightsDialog> createState() =>
      _HomeAssistantLightsDialogState();
}

class _HomeAssistantLightsDialogState extends State<HomeAssistantLightsDialog> {
  late final HomeAssistantLights _api =
      widget.lights ?? HomeAssistantLights(widget.config);
  late final HomeAssistantSender _sender =
      widget.sender ?? HomeAssistantSender(widget.config);

  List<RoomLight>? _lights;
  LightSetup? _setup;
  Set<String> _chosen = {};
  LightMood _mood = LightMood.normal;
  bool _busy = false;
  bool _trying = false;
  String? _status;
  bool _failed = false;

  /// Offered for pasting when Home Assistant does not take the automation.
  bool _offerCopy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _api.close();
    // A demo cut short must not leave the room in quiz light.
    if (_trying) {
      unawaited(_sender.closeWith(quizmoAborted));
    } else {
      _sender.close();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _status = null;
      _failed = false;
      _offerCopy = false;
    });
    try {
      await job();
    } on LightSetupException catch (error) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _status = _problemText(error);
        _offerCopy =
            _lights != null &&
            const {
              LightSetupProblem.notSupported,
              LightSetupProblem.notLoaded,
              LightSetupProblem.refused,
            }.contains(error.problem);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _problemText(LightSetupException error) => switch (error.problem) {
    LightSetupProblem.unreachable => context.tr(
      'Home Assistant ist nicht erreichbar. Prüfe die Adresse und ob dieses Gerät im selben Netz ist.',
    ),
    LightSetupProblem.badToken || LightSetupProblem.noAdmin => context.tr(
      'Home Assistant lehnt das Token ab. Erstelle es mit einem Administrator-Konto und füge es vollständig ein.',
    ),
    LightSetupProblem.notSupported => context.tr(
      'Dieses Home Assistant lässt Quizmo keine Automation anlegen.',
    ),
    LightSetupProblem.refused => context.tr(
      'Home Assistant hat die Automation abgelehnt: {0}',
      [error.detail],
    ),
    LightSetupProblem.notLoaded => context.tr(
      'Die Automation ist gespeichert, aber Home Assistant hat sie nicht geladen.',
    ),
  };

  Future<void> _load() => _run(() async {
    final lights = await _api.lights();
    final setup = await _api.current();
    if (!mounted) return;
    final known = {for (final light in lights) light.entityId};
    setState(() {
      _setup = setup;
      _chosen = {...?setup?.lightIds};
      _mood = setup?.mood ?? LightMood.normal;
      _lights = [
        ...lights,
        // Chosen earlier, but gone: shown so nobody wonders.
        for (final id in _chosen)
          if (!known.contains(id))
            RoomLight(
              entityId: id,
              name: id,
              ability: LightAbility.brightness,
              available: false,
            ),
      ];
    });
  });

  JsonMap _automation() => quizmoLightAutomation(
    lights: [
      for (final light in _lights!)
        if (_chosen.contains(light.entityId)) light,
    ],
    mood: _mood,
    alias: context.tr('Quizmo – Lichter'),
    description: context.tr(
      'Von Quizmo angelegt. Lichter und Wirkung änderst du am einfachsten in Quizmo unter Einstellungen → Home Assistant.',
    ),
  );

  /// Whether what is in Home Assistant is what is chosen here.
  bool get _stored =>
      _setup != null &&
      _setup!.mood == _mood &&
      _setup!.lightIds.length == _chosen.length &&
      _setup!.lightIds.containsAll(_chosen);

  Future<bool> _confirm(String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(context.tr('Abbrechen')),
            ),
            FilledButton(
              key: const ValueKey('ha-lights-confirm'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _save() => _run(() async {
    final automation = _automation();
    // Asked now, not when the dialog opened: it may have changed meanwhile.
    final now = await _api.current();
    if (!mounted) return;
    if (now != null &&
        now.editedByHand &&
        !await _confirm(
          context.tr(
            'Die Automation wurde in Home Assistant von Hand geändert. Sollen deine Änderungen dort überschrieben werden?',
          ),
          context.tr('Überschreiben'),
        )) {
      return;
    }
    await _api.save(automation);
    await widget.onStored?.call();
    if (!mounted) return;
    setState(() {
      _setup = LightSetup.fromAutomation(automation);
      _status = context.tr(
        'Fertig! Die Lichter reagieren ab dem nächsten Quiz.',
      );
    });
  });

  Future<void> _remove() => _run(() async {
    if (!await _confirm(
      context.tr('Automation „Quizmo – Lichter“ aus Home Assistant löschen?'),
      context.tr('Löschen'),
    )) {
      return;
    }
    await _api.remove();
    if (!mounted) return;
    setState(() {
      _setup = null;
      _status = context.tr('Entfernt. Die Lichter reagieren nicht mehr.');
    });
  });

  Future<void> _try() async {
    setState(() {
      _trying = true;
      _failed = false;
      _status = context.tr(
        'Die Lichter zeigen jetzt Start, Buzzer, Countdown, richtige Antwort und Ende.',
      );
    });
    String? error;
    for (final (event, pause) in lightDemo) {
      error = await _sender.test(event);
      if (!mounted) return;
      if (error != null) break;
      await Future<void>.delayed(pause);
      if (!mounted) return;
    }
    setState(() {
      _trying = false;
      _failed = error != null;
      _status = error == null
          ? context.tr('Das war’s. Danach leuchtet alles wieder wie vorher.')
          : context.tr('Fehlgeschlagen: {0}', [error]);
    });
  }

  Future<void> _copy() async {
    // JSON is valid YAML, so the editor of Home Assistant takes it as it is.
    await Clipboard.setData(
      ClipboardData(
        text: const JsonEncoder.withIndent('  ').convert(_automation()),
      ),
    );
    if (!mounted) return;
    setState(() {
      _failed = false;
      _status = context.tr(
        'Kopiert. Öffne in Home Assistant eine neue Automation, wähle im Menü ⋮ „In YAML bearbeiten“, ersetze alles und speichere.',
      );
    });
  }

  String _abilityText(LightAbility ability) => switch (ability) {
    LightAbility.color => context.tr('Farbe'),
    LightAbility.white => context.tr('Weißton und Helligkeit'),
    LightAbility.brightness => context.tr('Nur Helligkeit'),
    LightAbility.onOff => context.tr('Nur an und aus, keine Effekte'),
  };

  String _moodText(LightMood mood) => switch (mood) {
    LightMood.subtle => context.tr('Dezent'),
    LightMood.normal => context.tr('Normal'),
    LightMood.party => context.tr('Party'),
  };

  String _moodHint(LightMood mood) => switch (mood) {
    LightMood.subtle => context.tr('Nur sanfte Übergänge, kein Blinken.'),
    LightMood.normal => context.tr(
      'Die Lichter pulsieren in den letzten zehn Sekunden und am Ende.',
    ),
    LightMood.party => context.tr(
      'Viel Blinken, auch bei Jokern, Daily Double und ausgeschiedenen Teams.',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final lights = _lights;
    final locked = _busy || _trying;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(context.tr('Lichter einrichten')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (lights != null && lights.isEmpty)
                Text(context.tr('Home Assistant kennt noch keine Lichter.')),
              if (lights != null && lights.isNotEmpty) ...[
                Text(context.tr('Welche Lichter sollen mitspielen?')),
                for (final light in lights)
                  CheckboxListTile(
                    key: ValueKey('ha-light-${light.entityId}'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(light.name),
                    subtitle: Text(
                      [
                        ?light.area,
                        if (light.available)
                          _abilityText(light.ability)
                        else
                          context.tr('Nicht erreichbar'),
                      ].join(' · '),
                    ),
                    value: _chosen.contains(light.entityId),
                    onChanged: locked
                        ? null
                        : (value) => setState(() {
                            _chosen = value ?? false
                                ? {..._chosen, light.entityId}
                                : ({..._chosen}..remove(light.entityId));
                          }),
                  ),
                const SizedBox(height: QuizmoSpace.md),
                Text(context.tr('Wie lebhaft?')),
                const SizedBox(height: QuizmoSpace.sm),
                Wrap(
                  spacing: QuizmoSpace.sm,
                  runSpacing: QuizmoSpace.sm,
                  children: [
                    for (final mood in LightMood.values)
                      ChoiceChip(
                        key: ValueKey('ha-mood-${mood.name}'),
                        label: Text(_moodText(mood)),
                        selected: _mood == mood,
                        onSelected: locked
                            ? null
                            : (_) => setState(() => _mood = mood),
                      ),
                  ],
                ),
                const SizedBox(height: QuizmoSpace.sm),
                Text(
                  _moodHint(_mood),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (lights.any(
                  (light) =>
                      _chosen.contains(light.entityId) &&
                      light.ability == LightAbility.color,
                ))
                  Text(
                    context.tr('Farblampen zeigen beim Buzzer die Teamfarbe.'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
              if (_busy) ...[
                const SizedBox(height: QuizmoSpace.md),
                const LinearProgressIndicator(),
              ],
              if (_status case final status?) ...[
                const SizedBox(height: QuizmoSpace.md),
                Semantics(
                  liveRegion: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _failed ? Icons.error_outline : Icons.lightbulb_outline,
                        color: _failed ? scheme.error : null,
                      ),
                      const SizedBox(width: QuizmoSpace.sm),
                      Expanded(child: Text(status)),
                    ],
                  ),
                ),
              ],
              if (lights == null && !_busy)
                TextButton(
                  onPressed: _load,
                  child: Text(context.tr('Erneut versuchen')),
                ),
              if (_offerCopy && _chosen.isNotEmpty)
                TextButton.icon(
                  key: const ValueKey('ha-lights-copy'),
                  onPressed: _copy,
                  icon: const Icon(Icons.copy),
                  label: Text(context.tr('Automation kopieren')),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (_setup != null)
          TextButton(
            key: const ValueKey('ha-lights-remove'),
            onPressed: locked ? null : _remove,
            child: Text(context.tr('Entfernen')),
          ),
        TextButton(
          key: const ValueKey('ha-lights-try'),
          onPressed: locked || !_stored ? null : _try,
          child: Text(context.tr('Ausprobieren')),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('Schließen')),
        ),
        FilledButton(
          key: const ValueKey('ha-lights-save'),
          onPressed: locked || lights == null || _chosen.isEmpty ? null : _save,
          child: Text(
            _setup == null
                ? context.tr('Einrichten')
                : context.tr('Aktualisieren'),
          ),
        ),
      ],
    );
  }
}
