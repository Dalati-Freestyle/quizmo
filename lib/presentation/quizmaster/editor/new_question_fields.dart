import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';

import '../../../core/models/models.dart';
import '../../common/adaptive_layout.dart';
import '../../common/quizmo_theme.dart';

/// Frames the part of a form that holds the solution, so it is told apart
/// from what the players see: a tinted box with a tick and the word.
class SolutionBox extends StatelessWidget {
  /// Creates the frame around [child].
  const SolutionBox({required this.child, super.key});

  /// The fields of the solution.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = QuizmoColors.of(context);
    // A Material of its own: list tiles inside paint their ink on it.
    return Material(
      color: colors.successContainer.withValues(alpha: 0.28),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
        side: BorderSide(color: colors.success.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 16,
                  color: colors.success,
                ),
                const SizedBox(width: QuizmoSpace.xs),
                Text(
                  context.tr('Lösung'),
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(color: colors.success),
                ),
              ],
            ),
            const SizedBox(height: QuizmoSpace.md),
            child,
          ],
        ),
      ),
    );
  }
}

/// Shown where a solution would be entered in a quiz without solutions.
const kNoSolutionHint =
    'In diesem Modus gibt es keine richtige Lösung: Es punktet die seltenste Antwort.';

class NewQuestionFields extends StatefulWidget {
  const NewQuestionFields({
    required this.question,
    required this.onChanged,
    this.showSolution = true,
    super.key,
  });

  /// Whether the solution is edited; `false` in a quiz without solutions.
  final bool showSolution;
  final Question question;
  final ValueChanged<Map<String, Object?>> onChanged;
  @override
  State<NewQuestionFields> createState() => _NewQuestionFieldsState();
}

class _NewQuestionFieldsState extends State<NewQuestionFields> {
  late String content;
  late int edits;
  late bool manualGrading;
  late String unit;
  late String scale;
  late String minAccepted;
  late String maxAccepted;
  late bool toleranceOnly;
  late EstimationValueFormat valueFormat;

  /// `null`: not chosen yet (after a change of the kind).
  late bool? truth;

  /// Whether the lines of an ordering are the right order; asked for when
  /// the order is unknown (after a change of the kind).
  late bool orderConfirmed;

  /// The conventions for numbers, fixed while the question is open: a text
  /// must be read the way it was written into its field.
  bool? _german;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_german != null) return;
    _german = Localizations.localeOf(context).languageCode == 'de';
    final q = widget.question;
    valueFormat = q is EstimationQuestion
        ? q.valueFormat
        : EstimationValueFormat.number;
    content = switch (q) {
      ShortAnswerQuestion(:final acceptedAnswers) =>
        (acceptedAnswers ?? []).join('\n'),
      OrderingQuestion(:final items, :final correctOrder) =>
        (correctOrder ?? items.map((i) => i.id))
            .map(
              (id) => items.where((i) => i.id == id).firstOrNull?.label ?? '',
            )
            .join('\n'),
      MatchingQuestion(
        :final leftItems,
        :final rightItems,
        :final correctPairs,
      ) =>
        [
          // Without a stored pairing the items are listed side by side.
          for (final (index, i) in leftItems.indexed)
            '${i.label} = ${(correctPairs == null ? rightItems.elementAtOrNull(index) : rightItems.where((r) => r.id == correctPairs[i.id]).firstOrNull)?.label ?? ''}',
        ].join('\n'),
      EstimationQuestion(:final correctValue) => _value(correctValue),
      LocationQuestion() ||
      ImagePinQuestion() ||
      CreativeQuestion() ||
      TrueFalseQuestion() ||
      MultipleChoiceQuestion() ||
      BuzzerQuestion() => '',
    };
    edits = q is ShortAnswerQuestion ? q.maxEdits : 1;
    manualGrading = q is ShortAnswerQuestion && q.manualGrading;
    unit = q is EstimationQuestion ? q.unit : '';
    scale = q is EstimationQuestion ? _value(q.zeroScale) : '1';
    minAccepted = q is EstimationQuestion ? _value(q.minAccepted) : '';
    maxAccepted = q is EstimationQuestion ? _value(q.maxAccepted) : '';
    toleranceOnly = q is EstimationQuestion && q.toleranceOnly;
    truth = q is TrueFalseQuestion ? q.correctAnswer : true;
    orderConfirmed = q is! OrderingQuestion || q.correctOrder != null;
  }

  /// [value] in the chosen format: `33:58` for a time, `655` for a number.
  String _value(double? value) =>
      value == null ? '' : _text(valueFormat, value);

  /// With the decimal separator of the language, so that [_parse] never
  /// takes `1.234` for thousands.
  String _text(EstimationValueFormat format, double value) =>
      AppLocalizations.decimals(format.format(value), _german! ? 'de' : 'en');

  double? _parse(String text) => valueFormat.parse(text, german: _german!);

  /// `= 38:43` under a time field holding plain seconds such as `2323`,
  /// `= 40000` under `40.000`.
  String? _readBack(String text) =>
      switch (valueFormat.readBack(text, german: _german!)) {
        final read? => context.tr('= {0}', [DecimalText(read)]),
        null => null,
      };

  String? _optionalNumber(String? text) =>
      (text ?? '').trim().isEmpty || _parse(text!) != null
      ? null
      : valueFormat.isTime
      ? context.tr('Als {0} oder in Sekunden eingeben, z. B. {1}.', [
          valueFormat.pattern,
          valueFormat.example,
        ])
      : context.tr('Endliche Zahl angeben.');

  /// Rewrites every value in [format]; values that do not parse stay as
  /// they are, so the editor still reports them.
  void _changeFormat(EstimationValueFormat format) {
    String convert(String text) {
      final value = _parse(text);
      return value == null ? text : _text(format, value);
    }

    setState(() {
      content = convert(content);
      scale = convert(scale);
      minAccepted = convert(minAccepted);
      maxAccepted = convert(maxAccepted);
      valueFormat = format;
    });
    changed();
  }

  /// Text fields of values are rebuilt when the format changes.
  Key _valueKey(String name) => ValueKey('$name-${valueFormat.name}');

  /// The limits are required in the mode "tolerance only".
  String? _boundary(String? text) =>
      toleranceOnly && (text ?? '').trim().isEmpty
      ? context.tr('Pflichtfeld bei „Nur Toleranz“.')
      : _optionalNumber(text);

  List<String> get lines => content
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  void changed() {
    final fields = switch (widget.question) {
      ShortAnswerQuestion() => <String, Object?>{
        'acceptedAnswers': lines,
        'maxEdits': edits,
        'manualGrading': manualGrading,
      },
      OrderingQuestion() => _orderingFields(),
      MatchingQuestion() => _matchingFields(),
      EstimationQuestion() => <String, Object?>{
        'correctValue': _parse(content),
        'unit': unit,
        'zeroScale': _parse(scale),
        'minAccepted': _parse(minAccepted),
        'maxAccepted': _parse(maxAccepted),
        'toleranceOnly': toleranceOnly,
        'valueFormat': valueFormat == EstimationValueFormat.number
            ? null
            : valueFormat.name,
      },
      TrueFalseQuestion() => <String, Object?>{
        if (widget.showSolution) 'correctAnswer': truth,
      },
      LocationQuestion() ||
      ImagePinQuestion() ||
      CreativeQuestion() ||
      MultipleChoiceQuestion() ||
      BuzzerQuestion() => <String, Object?>{},
    };
    widget.onChanged(fields);
  }

  Map<String, Object?> _orderingFields() {
    final sorted = [...lines]..sort();
    return {
      'items': [
        for (final (i, label) in sorted.indexed)
          {'id': 'item-$i', 'label': label},
      ],
      // An order nobody confirmed is no solution.
      'correctOrder': orderConfirmed
          ? [for (final label in lines) 'item-${sorted.indexOf(label)}']
          : null,
    };
  }

  Map<String, Object?> _matchingFields() {
    final pairs = lines.map((l) => l.split('=')).toList();
    // IDs and public order are independent of the solution pairing.
    final right = pairs.map((p) => p.length == 2 ? p[1].trim() : '').toList()
      ..sort();
    // The same value may occur on several lines: each line gets its own item.
    final free = [for (final (i, label) in right.indexed) (i, label)];
    int take(String label) {
      final index = free.indexWhere((item) => item.$2 == label);
      return free.removeAt(index).$1;
    }

    return {
      'leftItems': [
        for (final (i, p) in pairs.indexed)
          {'id': 'left-$i', 'label': p.length == 2 ? p[0].trim() : ''},
      ],
      'rightItems': [
        for (final (i, label) in right.indexed)
          {'id': 'right-$i', 'label': label},
      ],
      'correctPairs': {
        for (final (i, p) in pairs.indexed)
          'left-$i': 'right-${take(p.length == 2 ? p[1].trim() : '')}',
      },
    };
  }

  /// The field that holds the solution (or, without solutions, the answers
  /// the players choose from), with what belongs to it.
  List<Widget> _answerFields(BuildContext context) => [
    if (widget.question is TrueFalseQuestion && !widget.showSolution)
      Text(context.tr("Die Spieler wählen zwischen Wahr und Falsch."))
    else if (widget.question is TrueFalseQuestion)
      SegmentedButton<bool>(
        key: const ValueKey('true-false-solution'),
        // Nothing chosen yet after a change of the kind: no guess.
        emptySelectionAllowed: true,
        segments: [
          ButtonSegment(
            value: true,
            icon: const Icon(Icons.check),
            label: Text(context.tr("Lösung: Wahr")),
          ),
          ButtonSegment(
            value: false,
            icon: const Icon(Icons.close),
            label: Text(context.tr("Lösung: Falsch")),
          ),
        ],
        selected: {?truth},
        onSelectionChanged: (selection) {
          setState(() => truth = selection.firstOrNull);
          changed();
        },
      )
    else
      TextFormField(
        key: widget.question is EstimationQuestion
            ? _valueKey('estimation-target')
            : null,
        initialValue: content,
        minLines: widget.question is EstimationQuestion ? 1 : 3,
        maxLines: 12,
        decoration: InputDecoration(
          labelText: switch (widget.question) {
            ShortAnswerQuestion() => context.tr(
              "Akzeptierte Antworten – eine pro Zeile",
            ),
            OrderingQuestion() =>
              widget.showSolution
                  ? context.tr(
                      "Elemente in korrekter Reihenfolge – eines pro Zeile",
                    )
                  : context.tr("Elemente – eines pro Zeile"),
            MatchingQuestion() =>
              widget.showSolution
                  ? context.tr("Paare – pro Zeile: links = rechts")
                  : context.tr(
                      "Elemente – pro Zeile: links = rechts (die Zuordnung wird nicht gespeichert)",
                    ),
            EstimationQuestion() =>
              valueFormat.isTime
                  ? context.tr('Korrekte Zeit ({0})', [valueFormat.pattern])
                  : context.tr("Korrekte Zahl"),
            LocationQuestion() ||
            ImagePinQuestion() ||
            CreativeQuestion() ||
            TrueFalseQuestion() ||
            MultipleChoiceQuestion() ||
            BuzzerQuestion() => 'Lösung',
          },
          helperText: widget.question is EstimationQuestion
              ? _readBack(content)
              : null,
        ),
        validator: widget.question is EstimationQuestion
            ? _optionalNumber
            : null,
        autovalidateMode: widget.question is EstimationQuestion
            ? AutovalidateMode.onUserInteraction
            : null,
        onChanged: (v) {
          // The field for the target 0 appears and disappears.
          setState(() => content = v);
          changed();
        },
      ),
    if (widget.question is OrderingQuestion &&
        widget.showSolution &&
        !orderConfirmed)
      CheckboxListTile(
        key: const ValueKey('confirm-order'),
        contentPadding: EdgeInsets.zero,
        value: orderConfirmed,
        title: Text(
          context.tr('Die Zeilen stehen in der richtigen Reihenfolge.'),
        ),
        subtitle: Text(
          context.tr('Die richtige Reihenfolge muss noch festgelegt werden.'),
        ),
        onChanged: (value) {
          setState(() => orderConfirmed = value ?? false);
          changed();
        },
      ),
    if (widget.question is MatchingQuestion && widget.showSolution) ...[
      const SizedBox(height: 8),
      Text(
        context.tr(
          "Gleiche Werte rechts dürfen mehrfach vorkommen; sie sind untereinander austauschbar.",
        ),
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.45,
    );
    final answers = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: _answerFields(context),
    );
    return PanelCard(
      title: widget.showSolution
          ? context.tr("Lösung und Einstellungen")
          : context.tr("Antwortmöglichkeiten"),
      icon: Icons.fact_check_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.showSolution) ...[
            Text(context.tr(kNoSolutionHint), style: quiet),
            const SizedBox(height: QuizmoSpace.md),
            answers,
          ] else
            SolutionBox(child: answers),
          const SizedBox(height: QuizmoSpace.xl),
          if (widget.question is ShortAnswerQuestion) ...[
            DropdownButtonFormField<bool>(
              initialValue: manualGrading,
              isExpanded: true,
              decoration: InputDecoration(labelText: context.tr('Bewertung')),
              items: [
                DropdownMenuItem(
                  value: false,
                  child: Text(context.tr('Automatisch')),
                ),
                DropdownMenuItem(
                  value: true,
                  child: Text(
                    context.tr('Manuell durch den Spielleiter'),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => manualGrading = value);
                changed();
              },
            ),
            const SizedBox(height: QuizmoSpace.lg),
            DropdownButtonFormField<int>(
              initialValue: edits,
              decoration: InputDecoration(
                labelText: context.tr("Erlaubte Zeichenänderungen"),
                helperText: manualGrading
                    ? context.tr(
                        'Bei manueller Bewertung gilt diese Toleranz nur für die Empfehlung. Der Spielleiter entscheidet.',
                      )
                    : null,
                helperMaxLines: 3,
              ),
              items: [
                for (var i = 0; i <= 5; i++)
                  DropdownMenuItem(value: i, child: Text('$i')),
              ],
              onChanged: (v) {
                edits = v!;
                changed();
              },
            ),
          ],
          if (widget.question is EstimationQuestion) ...[
            DropdownButtonFormField<EstimationValueFormat>(
              key: const ValueKey('estimation-format'),
              initialValue: valueFormat,
              isExpanded: true,
              decoration: InputDecoration(labelText: context.tr('Format')),
              items: [
                for (final format in EstimationValueFormat.values)
                  DropdownMenuItem(
                    value: format,
                    child: Text(
                      format.isTime
                          ? context.tr('Zeit ({0})', [format.pattern])
                          : context.tr('Zahl'),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (format) {
                if (format != null && format != valueFormat) {
                  _changeFormat(format);
                }
              },
            ),
            const SizedBox(height: QuizmoSpace.lg),
            TextFormField(
              initialValue: unit,
              decoration: InputDecoration(
                labelText: context.tr("Einheit (optional)"),
              ),
              onChanged: (v) {
                unit = v;
                changed();
              },
            ),
            const SizedBox(height: QuizmoSpace.lg),
            DropdownButtonFormField<bool>(
              key: const ValueKey('estimation-mode'),
              initialValue: toleranceOnly,
              isExpanded: true,
              decoration: InputDecoration(labelText: context.tr('Wertung')),
              items: [
                DropdownMenuItem(
                  value: false,
                  child: Text(
                    context.tr('Nach Abweichung'),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                DropdownMenuItem(
                  value: true,
                  child: Text(
                    context.tr('Nur Toleranz (richtig/falsch)'),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => toleranceOnly = value);
                changed();
              },
            ),
            const SizedBox(height: QuizmoSpace.md),
            if (toleranceOnly)
              Text(
                context.tr(
                  'Innerhalb der Grenzen volle Punkte, außerhalb keine.',
                ),
                style: quiet,
              )
            else ...[
              Text(
                context.tr(
                  "Punkte = Maximalpunkte × max(0, 1 − relative Abweichung).",
                ),
                style: quiet,
              ),
              // Only the target 0 needs a scale: the relative deviation is
              // undefined there. A stored scale is kept while hidden.
              if (_parse(content) == 0) ...[
                const SizedBox(height: QuizmoSpace.lg),
                TextFormField(
                  key: _valueKey('estimation-zero-scale'),
                  initialValue: scale,
                  decoration: InputDecoration(
                    labelText: context.tr(
                      "Abweichung für 0 Punkte bei Zielwert 0",
                    ),
                    helperText: _readBack(scale),
                  ),
                  onChanged: (v) {
                    setState(() => scale = v);
                    changed();
                  },
                ),
              ],
            ],
            const SizedBox(height: QuizmoSpace.lg),
            Text(
              toleranceOnly
                  ? context.tr('Toleranz')
                  : context.tr('Toleranz (optional)'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: QuizmoSpace.xs),
            Text(
              context.tr(
                'Antworten von der Unter- bis zur Obergrenze gelten als vollständig richtig.',
              ),
              style: quiet,
            ),
            const SizedBox(height: QuizmoSpace.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    key: _valueKey('estimation-min'),
                    initialValue: minAccepted,
                    decoration: InputDecoration(
                      labelText: context.tr('Untergrenze'),
                      helperText: _readBack(minAccepted),
                    ),
                    validator: _boundary,
                    onChanged: (v) {
                      setState(() => minAccepted = v);
                      changed();
                    },
                  ),
                ),
                const SizedBox(width: QuizmoSpace.md),
                Expanded(
                  child: TextFormField(
                    key: _valueKey('estimation-max'),
                    initialValue: maxAccepted,
                    decoration: InputDecoration(
                      labelText: context.tr('Obergrenze'),
                      helperText: _readBack(maxAccepted),
                    ),
                    validator: _boundary,
                    onChanged: (v) {
                      setState(() => maxAccepted = v);
                      changed();
                    },
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
