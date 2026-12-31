import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../l10n/app_localizations.dart';

import '../../../core/models/models.dart';
import '../../common/location_map.dart';
import '../../common/pin_picture.dart';
import '../../common/quizmo_theme.dart';

/// How a question view behaves when the team shares one answer: it stays
/// editable after sending, and sending again replaces [valid].
final class TeamAnswerMode {
  const TeamAnswerMode({this.valid, this.own});

  /// The answer of the team that counts right now.
  final AnswerSubmission? valid;

  /// The last answer this player sent.
  final AnswerSubmission? own;
}

/// Submit button that stays coloured once the answer was sent, so the
/// player keeps seeing that the press counted.
class AnswerSubmitButton extends StatelessWidget {
  const AnswerSubmitButton({
    required this.label,
    required this.sent,
    required this.onPressed,
    this.replaces = false,
    super.key,
  });

  final String label;
  final bool sent;

  /// Whether sending replaces an answer the team already gave.
  final bool replaces;
  final VoidCallback? onPressed;

  /// Height of the main action of an answer: easy to hit with a thumb.
  static const height = 56.0;

  @override
  Widget build(BuildContext context) {
    final colors = QuizmoColors.of(context);
    const size = Size.fromHeight(height);
    if (!sent) {
      return FilledButton(
        style: FilledButton.styleFrom(minimumSize: size),
        onPressed: onPressed,
        child: Text(replaces ? context.tr('Antwort ersetzen') : label),
      );
    }
    // Sent: the button turns into a green receipt and stays that way.
    return FilledButton.icon(
      key: const ValueKey('answer-sent'),
      onPressed: null,
      style: FilledButton.styleFrom(
        minimumSize: size,
        disabledBackgroundColor: colors.success,
        disabledForegroundColor: colors.onSuccess,
      ),
      icon: const Icon(Icons.check_circle),
      label: Text(context.tr('Gesendet')),
    );
  }
}

/// Type of the question text on a player device: the largest text of the
/// page, one step smaller for a long question so it still fits a phone.
TextStyle? promptStyle(BuildContext context, Question question) {
  final text = Theme.of(context).textTheme;
  return question.prompt.length <= 60
      ? text.headlineMedium
      : text.headlineSmall;
}

/// Decoration of an answer field: roomier than a form field, with input in
/// a size that is readable at arm's length.
InputDecoration answerFieldDecoration({
  required String labelText,
  String? hintText,
  String? helperText,
  String? suffixText,
  String? errorText,
}) => InputDecoration(
  labelText: labelText,
  hintText: hintText,
  helperText: helperText,
  suffixText: suffixText,
  errorText: errorText,
  errorMaxLines: 3,
  isDense: false,
  contentPadding: const EdgeInsets.symmetric(
    horizontal: QuizmoSpace.lg,
    vertical: QuizmoSpace.lg,
  ),
);

/// Text style of what a player types as an answer.
TextStyle? answerInputStyle(BuildContext context) =>
    Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 18);

class ShortAnswerQuestionView extends StatefulWidget {
  const ShortAnswerQuestionView({
    required this.question,
    required this.enabled,
    required this.onSubmit,
    this.submitted = false,
    this.team,
    this.onChanged,
    super.key,
  });
  final ShortAnswerQuestion question;
  final bool enabled;
  final ValueChanged<String> onSubmit;

  /// Whether this player's answer was sent in the running round.
  final bool submitted;

  /// Set when the team shares one answer.
  final TeamAnswerMode? team;

  /// Called with every change of the input, before it is sent.
  final ValueChanged<String?>? onChanged;
  @override
  State<ShortAnswerQuestionView> createState() =>
      _ShortAnswerQuestionViewState();
}

class _ShortAnswerQuestionViewState extends State<ShortAnswerQuestionView> {
  final controller = TextEditingController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: controller,
        enabled: widget.enabled,
        maxLength: 2000,
        style: answerInputStyle(context),
        decoration: answerFieldDecoration(
          labelText: context.tr("Deine Antwort"),
        ),
        onChanged: (text) {
          setState(() {});
          widget.onChanged?.call(text.trim().isEmpty ? null : text.trim());
        },
        onSubmitted: (_) => submit(),
      ),
      const SizedBox(height: 16),
      AnswerSubmitButton(
        sent: sent,
        replaces: widget.team?.valid != null,
        onPressed: widget.enabled && controller.text.trim().isNotEmpty
            ? submit
            : null,
        label: context.tr("Antwort senden"),
      ),
    ],
  );
  bool get sent => switch (widget.team) {
    null => widget.submitted,
    TeamAnswerMode(valid: ShortAnswer(:final text)) =>
      text.trim() == controller.text.trim(),
    _ => false,
  };
  void submit() {
    if (widget.enabled && !sent && controller.text.trim().isNotEmpty) {
      widget.onSubmit(controller.text.trim());
    }
  }
}

class OrderingQuestionView extends StatefulWidget {
  const OrderingQuestionView({
    required this.question,
    required this.enabled,
    required this.onSubmit,
    this.submitted = false,
    this.team,
    this.onChanged,
    super.key,
  });
  final OrderingQuestion question;
  final bool enabled;
  final ValueChanged<List<String>> onSubmit;
  final bool submitted;

  /// Set when the team shares one answer.
  final TeamAnswerMode? team;

  /// Called with every change of the input, before it is sent.
  final ValueChanged<List<String>>? onChanged;
  @override
  State<OrderingQuestionView> createState() => _OrderingQuestionViewState();
}

class _OrderingQuestionViewState extends State<OrderingQuestionView> {
  late List<AnswerOption> items;
  @override
  void initState() {
    super.initState();
    // The same mixed order as on every other device, never the solution.
    items = widget.question.displayItems;
  }

  void move(int index, int offset) {
    setState(() {
      final item = items.removeAt(index);
      items.insert(index + offset, item);
    });
    widget.onChanged?.call([for (final item in items) item.id]);
  }

  bool get sent => switch (widget.team) {
    null => widget.submitted,
    TeamAnswerMode(valid: OrderingAnswer(:final itemIds)) => sameOrder(
      itemIds,
      [for (final item in items) item.id],
    ),
    _ => false,
  };
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, item) in items.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
          child: _OrderingRow(
            position: i + 1,
            label: item.label,
            onUp: widget.enabled && i > 0 ? () => move(i, -1) : null,
            onDown: widget.enabled && i < items.length - 1
                ? () => move(i, 1)
                : null,
          ),
        ),
      const SizedBox(height: 16),
      AnswerSubmitButton(
        sent: sent,
        replaces: widget.team?.valid != null,
        onPressed: widget.enabled
            ? () => widget.onSubmit(items.map((i) => i.id).toList())
            : null,
        label: context.tr("Reihenfolge senden"),
      ),
    ],
  );
}

/// One item of an ordering question: its place, its text and the two
/// buttons that move it.
class _OrderingRow extends StatelessWidget {
  const _OrderingRow({
    required this.position,
    required this.label,
    required this.onUp,
    required this.onDown,
  });

  final int position;
  final String label;
  final VoidCallback? onUp;
  final VoidCallback? onDown;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          QuizmoSpace.md,
          QuizmoSpace.xs,
          QuizmoSpace.xs,
          QuizmoSpace.xs,
        ),
        child: Row(
          children: [
            Text(
              '$position.',
              style: theme.textTheme.titleLarge?.copyWith(
                fontSize: 20,
                color: scheme.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: QuizmoSpace.md),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.sm),
                child: Text(
                  label,
                  style: theme.textTheme.titleMedium?.copyWith(height: 1.25),
                ),
              ),
            ),
            const SizedBox(width: QuizmoSpace.xs),
            IconButton(
              tooltip: context.tr("{0} nach oben", [label]),
              onPressed: onUp,
              icon: const Icon(Icons.arrow_upward),
            ),
            IconButton(
              tooltip: context.tr("{0} nach unten", [label]),
              onPressed: onDown,
              icon: const Icon(Icons.arrow_downward),
            ),
          ],
        ),
      ),
    );
  }
}

class MatchingQuestionView extends StatefulWidget {
  const MatchingQuestionView({
    required this.question,
    required this.enabled,
    required this.onSubmit,
    this.submitted = false,
    this.team,
    this.onChanged,
    super.key,
  });
  final MatchingQuestion question;
  final bool enabled;
  final ValueChanged<Map<String, String>> onSubmit;
  final bool submitted;

  /// Set when the team shares one answer.
  final TeamAnswerMode? team;

  /// Called with every change of the input, before it is sent.
  final ValueChanged<Map<String, String>>? onChanged;
  @override
  State<MatchingQuestionView> createState() => _MatchingQuestionViewState();
}

class _MatchingQuestionViewState extends State<MatchingQuestionView> {
  final pairs = <String, String>{};

  /// The open choice, so it never stays above the next question.
  BuildContext? _sheet;

  @override
  void didUpdateWidget(MatchingQuestionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || widget.question.id != oldWidget.question.id) {
      _closeSheet();
    }
  }

  @override
  void dispose() {
    _closeSheet();
    super.dispose();
  }

  void _closeSheet() {
    final sheet = _sheet;
    _sheet = null;
    if (sheet == null) return;
    // Not while the tree is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!sheet.mounted) return;
      final route = ModalRoute.of(sheet);
      if (route != null && route.isActive) {
        Navigator.of(sheet).removeRoute(route);
      }
    });
  }

  bool get sent => switch (widget.team) {
    null => widget.submitted,
    TeamAnswerMode(valid: MatchingAnswer(pairs: final valid)) =>
      valid.length == pairs.length &&
          valid.entries.every((entry) => pairs[entry.key] == entry.value),
    _ => false,
  };

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final stacked =
          constraints.maxWidth / MediaQuery.textScalerOf(context).scale(1) <
          480;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final left in widget.question.displayLeftItems)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Builder(
                builder: (context) {
                  final label = Text(
                    left.label,
                    style: Theme.of(context).textTheme.titleMedium,
                  );
                  final used = pairs.values.toSet();
                  final right = widget.question.displayRightItems;
                  final options = [
                    ...right.where((r) => !used.contains(r.id)),
                    ...right.where((r) => used.contains(r.id)),
                  ];
                  final selected = options
                      .where((r) => r.id == pairs[left.id])
                      .firstOrNull;
                  final field = OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    icon: const Icon(Icons.expand_more),
                    label: Text(selected?.label ?? context.tr("Zuordnen")),
                    onPressed: !widget.enabled
                        ? null
                        : () async {
                            final value = await showModalBottomSheet<String>(
                              context: context,
                              showDragHandle: true,
                              isScrollControlled: true,
                              constraints: BoxConstraints(
                                maxHeight:
                                    MediaQuery.sizeOf(context).height * .9,
                              ),
                              builder: (context) => PointerInterceptor(
                                child: SafeArea(
                                  child: ListView(
                                    shrinkWrap: true,
                                    children: [
                                      Builder(
                                        builder: (context) {
                                          _sheet = context;
                                          return ListTile(
                                            title: Text(left.label),
                                          );
                                        },
                                      ),
                                      if (selected != null)
                                        ListTile(
                                          title: Text(
                                            context.tr("Auswahl löschen"),
                                          ),
                                          onTap: () =>
                                              Navigator.pop(context, ''),
                                        ),
                                      for (final right in options)
                                        ListTile(
                                          title: Text(right.label),
                                          selected: right.id == selected?.id,
                                          enabled:
                                              !used.contains(right.id) ||
                                              right.id == selected?.id,
                                          onTap: () =>
                                              Navigator.pop(context, right.id),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                            _sheet = null;
                            if (!mounted || !widget.enabled || value == null) {
                              return;
                            }
                            setState(() {
                              if (value.isEmpty) {
                                pairs.remove(left.id);
                              } else {
                                pairs[left.id] = value;
                              }
                            });
                            widget.onChanged?.call({...pairs});
                          },
                  );
                  return stacked
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [label, const SizedBox(height: 12), field],
                        )
                      : Row(
                          children: [
                            Expanded(child: label),
                            const SizedBox(width: 16),
                            Expanded(child: field),
                          ],
                        );
                },
              ),
            ),
          const SizedBox(height: 16),
          AnswerSubmitButton(
            sent: sent,
            replaces: widget.team?.valid != null,
            onPressed:
                widget.enabled &&
                    pairs.length == widget.question.leftItems.length &&
                    pairs.values.toSet().length == pairs.length
                ? () => widget.onSubmit({...pairs})
                : null,
            label: context.tr("Zuordnung senden"),
          ),
        ],
      );
    },
  );
}

class EstimationQuestionView extends StatefulWidget {
  const EstimationQuestionView({
    required this.question,
    required this.enabled,
    required this.onSubmit,
    this.submitted = false,
    this.team,
    this.onChanged,
    super.key,
  });
  final EstimationQuestion question;
  final bool enabled;
  final ValueChanged<double> onSubmit;
  final bool submitted;

  /// Set when the team shares one answer.
  final TeamAnswerMode? team;

  /// Called with every change of the input, before it is sent.
  final ValueChanged<double?>? onChanged;
  @override
  State<EstimationQuestionView> createState() => _EstimationQuestionViewState();
}

class _EstimationQuestionViewState extends State<EstimationQuestionView> {
  String text = '';
  EstimationValueFormat get format => widget.question.valueFormat;
  bool get german => Localizations.localeOf(context).languageCode == 'de';
  double? get value => format.parse(text, german: german);

  bool get sent => switch (widget.team) {
    null => widget.submitted,
    TeamAnswerMode(valid: EstimationAnswer(value: final valid)) =>
      valid == value,
    _ => false,
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        key: const ValueKey('estimation-input'),
        enabled: widget.enabled,
        // A time needs the colon, which number pads often lack.
        keyboardType: format.isTime
            ? TextInputType.datetime
            : const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
        style: answerInputStyle(context),
        decoration: answerFieldDecoration(
          labelText: context.tr("Deine Schätzung"),
          hintText: format.isTime ? format.pattern : null,
          // Seconds in a time format and thousands: show what is sent.
          helperText: switch (format.readBack(text, german: german)) {
            final read? => context.tr('= {0}', [DecimalText(read)]),
            null => null,
          },
          suffixText: widget.question.unit,
          errorText: text.trim().isEmpty || value != null
              ? null
              : format.isTime
              ? context.tr('Als {0} oder in Sekunden eingeben, z. B. {1}.', [
                  format.pattern,
                  format.example,
                ])
              : context.tr('Zahl eingeben, z. B. {0}.', [format.example]),
        ),
        onChanged: (v) {
          setState(() => text = v);
          widget.onChanged?.call(value);
        },
        // Enter sends, like in every other text field.
        onSubmitted: (_) {
          if (widget.enabled && value != null) widget.onSubmit(value!);
        },
      ),
      const SizedBox(height: 16),
      AnswerSubmitButton(
        sent: sent,
        replaces: widget.team?.valid != null,
        onPressed: widget.enabled && value != null
            ? () => widget.onSubmit(value!)
            : null,
        label: context.tr("Schätzung senden"),
      ),
    ],
  );
}

class TrueFalseQuestionView extends StatefulWidget {
  const TrueFalseQuestionView({
    required this.question,
    required this.enabled,
    required this.onSubmit,
    this.submitted = false,
    this.chosen,
    this.team,
    super.key,
  });
  final TrueFalseQuestion question;
  final bool enabled;
  final ValueChanged<bool> onSubmit;
  final bool submitted;

  /// The answer of this player from the snapshot, when it is known.
  final bool? chosen;

  /// Set when the team shares one answer.
  final TeamAnswerMode? team;

  @override
  State<TrueFalseQuestionView> createState() => _TrueFalseQuestionViewState();
}

class _TrueFalseQuestionViewState extends State<TrueFalseQuestionView> {
  bool? _pressed;

  @override
  void didUpdateWidget(TrueFalseQuestionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A rejected answer unlocks the buttons again: forget the old press.
    if (oldWidget.submitted && !widget.submitted) _pressed = null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final team = widget.team;
    // In a team the own last press stays marked while it may be replaced.
    final chosen =
        (team == null ? null : _pressed) ??
        widget.chosen ??
        (widget.submitted ? _pressed : null);
    final counts = switch (team?.valid) {
      TrueFalseAnswer(:final value) => value,
      _ => null,
    };
    Widget option(bool value, IconData icon, String label) {
      final selected = chosen == value;
      return FilledButton.tonalIcon(
        key: ValueKey('true-false-$value'),
        onPressed:
            widget.enabled && (team == null ? chosen == null : counts != value)
            ? () {
                setState(() => _pressed = value);
                widget.onSubmit(value);
              }
            : null,
        // The chosen side keeps its colour (and gets a check and an
        // outline) after the press locked both buttons.
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 72),
          padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.sm),
          textStyle: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontSize: 18, fontWeight: FontWeight.w700),
          backgroundColor: selected ? scheme.primaryContainer : null,
          foregroundColor: selected ? scheme.onPrimaryContainer : null,
          disabledBackgroundColor: selected ? scheme.primaryContainer : null,
          disabledForegroundColor: selected ? scheme.onPrimaryContainer : null,
          side: selected ? BorderSide(color: scheme.primary, width: 2) : null,
        ),
        icon: Icon(selected ? Icons.check_circle : icon),
        // Never broken inside a word on a phone.
        label: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.tr(label)),
              if (counts == value)
                Text(
                  context.tr('Teamantwort'),
                  style: const TextStyle(fontSize: 13),
                ),
            ],
          ),
        ),
      );
    }

    final yes = option(true, Icons.check, "Wahr");
    final no = option(false, Icons.close, "Falsch");
    return LayoutBuilder(
      builder: (context, constraints) {
        // Side by side when both fit, else one below the other: always the
        // full width, never two small pills.
        final narrow =
            constraints.maxWidth / MediaQuery.textScalerOf(context).scale(1) <
            300;
        return narrow
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  yes,
                  const SizedBox(height: QuizmoSpace.md),
                  no,
                ],
              )
            : Row(
                children: [
                  Expanded(child: yes),
                  const SizedBox(width: QuizmoSpace.md),
                  Expanded(child: no),
                ],
              );
      },
    );
  }
}

/// Players move and zoom the map, put their marker and confirm it.
class LocationQuestionView extends StatefulWidget {
  const LocationQuestionView({
    required this.question,
    required this.enabled,
    required this.onSubmit,
    this.submitted = false,
    this.team,
    this.onChanged,
    super.key,
  });
  final LocationQuestion question;
  final bool enabled;
  final ValueChanged<GeoPoint> onSubmit;
  final bool submitted;

  /// Set when the team shares one answer.
  final TeamAnswerMode? team;

  /// Called with every new marker, before it is sent.
  final ValueChanged<GeoPoint>? onChanged;

  @override
  State<LocationQuestionView> createState() => _LocationQuestionViewState();
}

class _LocationQuestionViewState extends State<LocationQuestionView> {
  GeoPoint? marker;

  bool get sent => switch (widget.team) {
    null => widget.submitted,
    TeamAnswerMode(valid: LocationAnswer(:final latitude, :final longitude)) =>
      marker == GeoPoint(latitude, longitude),
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final height = (MediaQuery.sizeOf(context).height * 0.55).clamp(
      220.0,
      520.0,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('Tippe auf die Karte, um deine Markierung zu setzen.'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: height,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(QuizmoRadius.md),
            child: LocationMap(
              center: widget.question.startCenter,
              zoom: widget.question.startZoom,
              pins: [
                if (marker case final point?)
                  LocationPin(
                    point: point,
                    color: Theme.of(context).colorScheme.primary,
                  ),
              ],
              onTap: widget.enabled
                  ? (point) {
                      setState(() => marker = point);
                      widget.onChanged?.call(point);
                    }
                  : null,
            ),
          ),
        ),
        if (marker case final point?) ...[
          const SizedBox(height: 4),
          Text(point.label, style: Theme.of(context).textTheme.bodySmall),
        ],
        const SizedBox(height: 12),
        AnswerSubmitButton(
          sent: sent,
          replaces: widget.team?.valid != null,
          onPressed: widget.enabled && marker != null && !sent
              ? () => widget.onSubmit(marker!)
              : null,
          label: context.tr('Markierung bestätigen'),
        ),
      ],
    );
  }
}

/// Players tap a spot on the picture (or pick a grid cell with the keyboard)
/// and confirm it (#99).
class ImagePinQuestionView extends StatefulWidget {
  const ImagePinQuestionView({
    required this.question,
    required this.enabled,
    required this.onSubmit,
    this.baseUri,
    this.submitted = false,
    this.team,
    this.onChanged,
    this.revealRound,
    super.key,
  });
  final ImagePinQuestion question;
  final RoundState? revealRound;
  final bool enabled;
  final void Function(double x, double y) onSubmit;
  final Uri? baseUri;
  final bool submitted;

  /// Set when the team shares one answer.
  final TeamAnswerMode? team;

  /// Called with every new spot, before it is sent.
  final void Function(double x, double y)? onChanged;

  @override
  State<ImagePinQuestionView> createState() => _ImagePinQuestionViewState();
}

class _ImagePinQuestionViewState extends State<ImagePinQuestionView> {
  (double, double)? spot;

  bool get sent => switch (widget.team) {
    null => widget.submitted,
    TeamAnswerMode(valid: ImagePinAnswer(:final x, :final y)) => spot == (x, y),
    _ => false,
  };

  void _set(double x, double y) {
    setState(() => spot = (x, y));
    widget.onChanged?.call(x, y);
  }

  static const _cells = 5;

  @override
  Widget build(BuildContext context) {
    final height = (MediaQuery.sizeOf(context).height * 0.55).clamp(
      220.0,
      560.0,
    );
    final scheme = Theme.of(context).colorScheme;
    final current = spot;
    // Keyboard and screen reader path: a 5 × 5 grid over the picture.
    final grid = DropdownButtonFormField<String>(
      key: const ValueKey('pin-grid-cell'),
      initialValue: current == null
          ? null
          : pinSpotLabel(current.$1, current.$2),
      decoration: InputDecoration(
        labelText: context.tr('Oder Rasterfeld wählen (A1 = oben links)'),
      ),
      items: [
        for (var row = 0; row < _cells; row++)
          for (var column = 0; column < _cells; column++)
            DropdownMenuItem(
              value: '${String.fromCharCode(65 + column)}${row + 1}',
              child: Text('${String.fromCharCode(65 + column)}${row + 1}'),
            ),
      ],
      onChanged: widget.enabled
          ? (value) {
              if (value == null) return;
              final column = value.codeUnitAt(0) - 65;
              final row = int.parse(value.substring(1)) - 1;
              _set((column + 0.5) / _cells, (row + 0.5) / _cells);
            }
          : null,
    );
    final confirm = AnswerSubmitButton(
      sent: sent,
      replaces: widget.team?.valid != null,
      onPressed: widget.enabled && current != null && !sent
          ? () => widget.onSubmit(current.$1, current.$2)
          : null,
      label: context.tr('Markierung bestätigen'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('Tippe auf das Bild, um deine Markierung zu setzen.'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        PinPicture(
          question: widget.question,
          baseUri: widget.baseUri,
          revealRound: widget.revealRound,
          maxHeight: height,
          marks: [
            if (current != null)
              PinMark(x: current.$1, y: current.$2, color: scheme.primary),
          ],
          onTap: widget.enabled ? _set : null,
        ),
        const SizedBox(height: 8),
        // Next to each other where there is room: the picture stays larger.
        LayoutBuilder(
          builder: (context, box) => box.maxWidth < 640
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [grid, const SizedBox(height: 12), confirm],
                )
              : Row(
                  children: [
                    Expanded(child: grid),
                    const SizedBox(width: QuizmoSpace.md),
                    Expanded(child: confirm),
                  ],
                ),
        ),
      ],
    );
  }
}
