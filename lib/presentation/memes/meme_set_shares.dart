/// Shares of the meme sets of a party (#164): how likely a drawn template
/// comes from which set. The editor sets the quiz's own shares, the host
/// changes them for the session; both use the same sliders and chart.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/engine/meme_rules.dart';
import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_library_access.dart';
import 'meme_server_access.dart';

/// A set as the shares show it: [count] templates of its own.
typedef MemeShareSet = ({String id, String name, int count, int elsewhere});

/// The sets of [format] with their sizes, as the party would count them: a
/// template in several sets belongs to the first one ([MemeShareSet]'s
/// `elsewhere` are the ones counted before).
List<MemeShareSet> memeShareSetsOf(MemeFormat format, MemeLibrary library) {
  final seen = <String>{};
  return [
    for (final ref in format.sets)
      if (library.sets[ref.id] case final set?)
        () {
          final own = set.imageIds.where(seen.add).length;
          return (
            id: ref.id,
            name: set.name,
            count: own,
            elsewhere: set.imageIds.length - own,
          );
        }()
      else
        (
          id: ref.id,
          name: ref.name,
          count: MemeServerAccess.instance.info(ref.id)?.count ?? 0,
          elsewhere: 0,
        ),
  ];
}

/// A colour per set. The name always stands next to it.
Color _colorOf(BuildContext context, int index) => paintedTeamColor(
  context,
  TeamColor.values[index * 5 % TeamColor.values.length].argb,
);

String _percent(double share) => share <= 0
    ? '0 %'
    : share < 0.01
    ? '< 1 %'
    : '${(share * 100).round()} %';

/// The shares in the quiz editor.
class MemeFormatShares extends StatelessWidget {
  /// Creates the section; it hides itself for fewer than two sets.
  const MemeFormatShares({
    required this.format,
    required this.onChanged,
    super.key,
  });

  final MemeFormat format;
  final ValueChanged<MemeFormat> onChanged;

  @override
  Widget build(BuildContext context) => format.sets.length < 2
      ? const SizedBox.shrink()
      : ValueListenableBuilder(
          valueListenable: MemeServerAccess.instance.catalog,
          builder: (context, _, _) => ValueListenableBuilder<MemeLibrary?>(
            valueListenable: MemeLibraryAccess.instance.library,
            builder: (context, library, _) => library == null
                ? const SizedBox.shrink()
                : MemeSharesEditor(
                    sets: memeShareSetsOf(format, library),
                    weights: format.weights,
                    onChanged: (weights) =>
                        onChanged(format.copyWith(weights: weights)),
                  ),
          ),
        );
}

/// Sliders and chart; [onChanged] gets the new weights, empty for "by size".
class MemeSharesEditor extends StatelessWidget {
  /// Creates the editor.
  const MemeSharesEditor({
    required this.sets,
    required this.weights,
    required this.onChanged,
    super.key,
  });

  final List<MemeShareSet> sets;
  final Map<String, int> weights;
  final ValueChanged<Map<String, int>> onChanged;

  Map<String, int> get _sizes => {for (final set in sets) set.id: set.count};

  /// Own shares start as they are by size, so switching changes nothing yet.
  Map<String, int> _own() {
    if (weights.isNotEmpty) return weights;
    final shares = memeSetShares(sizes: _sizes, weights: const {});
    return {
      for (final set in sets)
        set.id: set.count == 0
            ? 0
            : math.max(1, ((shares[set.id] ?? 0) * 100).round()),
    };
  }

  void _set(String id, int weight) {
    final next = {..._own(), id: weight};
    // Something must be left to draw from.
    if (next.values.every((weight) => weight == 0)) return;
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shares = memeSetShares(sizes: _sizes, weights: weights);
    final bySize = memeSetShares(sizes: _sizes, weights: const {});
    final own = _own();
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final rows = [
      for (final (index, set) in sets.indexed) ...[
        if (index > 0) const Divider(),
        Row(
          children: [
            _Mark(color: _colorOf(context, index)),
            const SizedBox(width: QuizmoSpace.sm),
            Expanded(child: Text(set.name, style: theme.textTheme.titleSmall)),
            Text(
              _percent(shares[set.id] ?? 0),
              key: ValueKey('meme-share-percent-${set.id}'),
              style: theme.textTheme.titleMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        Text(
          [
            context.tr('{0} Vorlagen', [set.count]),
            if (weights.isNotEmpty)
              context.tr('nach Größe {0}', [_percent(bySize[set.id] ?? 0)]),
            if ((shares[set.id] ?? 0) == 0)
              context.tr('wird nie gezogen')
            else
              context.tr('im Schnitt eine von {0}', [
                _oneIn(context, shares[set.id]!),
              ]),
            if (set.elsewhere > 0)
              context.tr('{0} weitere zählen bei einem Set davor', [
                set.elsewhere,
              ]),
          ].join(' · '),
          style: quiet,
        ),
        Slider(
          key: ValueKey('meme-share-${set.id}'),
          value: (own[set.id] ?? 0).toDouble(),
          max: 100,
          divisions: 100,
          label: '${own[set.id] ?? 0}',
          semanticFormatterCallback: (value) =>
              context.tr('Gewicht von „{0}“: {1}', [set.name, value.round()]),
          onChanged: set.count == 0
              ? null
              : (value) => _set(set.id, value.round()),
        ),
      ],
    ];
    final chart = ExcludeSemantics(
      child: AspectRatio(
        aspectRatio: 1,
        child: CustomPaint(
          painter: _PiePainter(
            parts: [
              for (final (index, set) in sets.indexed)
                (share: shares[set.id] ?? 0, color: _colorOf(context, index)),
            ],
            gap: scheme.surface,
          ),
          child: Center(
            child: Text(
              context.tr('{0} Vorlagen', [
                sets.fold<int>(0, (sum, set) => sum + set.count),
              ]),
              textAlign: TextAlign.center,
              style: theme.textTheme.labelMedium,
            ),
          ),
        ),
      ),
    );
    return Column(
      key: const ValueKey('meme-shares'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('Anteile der Meme-Sets'),
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: QuizmoSpace.xs),
        Text(
          context.tr(
            'Wie wahrscheinlich eine gezogene Vorlage (auch beim Neu ziehen) aus welchem Set kommt, unabhängig davon, wie viele Vorlagen es hat.',
          ),
          style: quiet,
        ),
        const SizedBox(height: QuizmoSpace.sm),
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: false, label: Text(context.tr('Nach Größe'))),
            ButtonSegment(
              value: true,
              label: Text(context.tr('Eigene Anteile')),
            ),
          ],
          selected: {weights.isNotEmpty},
          onSelectionChanged: (selected) =>
              onChanged(selected.single ? _own() : const {}),
        ),
        const SizedBox(height: QuizmoSpace.md),
        LayoutBuilder(
          builder: (context, constraints) {
            final sliders = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            );
            return constraints.maxWidth < 560
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(child: SizedBox(width: 180, child: chart)),
                      const SizedBox(height: QuizmoSpace.md),
                      sliders,
                    ],
                  )
                : Row(
                    children: [
                      Expanded(child: sliders),
                      const SizedBox(width: QuizmoSpace.xl),
                      SizedBox(width: 200, child: chart),
                    ],
                  );
          },
        ),
      ],
    );
  }

  static String _oneIn(BuildContext context, double share) {
    final value = 1 / share;
    if (value >= 10) return '${value.round()}';
    final text = value.toStringAsFixed(1);
    if (text.endsWith('.0')) return text.substring(0, text.length - 2);
    return Localizations.localeOf(context).languageCode == 'de'
        ? text.replaceAll('.', ',')
        : text;
  }
}

/// The host's short view: a bar, the quiz's share and the one of this
/// session per set; the dialog holds the sliders.
class MemeSessionShares extends StatelessWidget {
  /// Creates the view.
  const MemeSessionShares({
    required this.meme,
    required this.engine,
    super.key,
  });

  final MemeState meme;
  final QuizEngineBloc engine;

  Future<void> _edit(BuildContext context) async {
    final weights = await showDialog<Map<String, int>>(
      context: context,
      builder: (_) => _SharesDialog(
        sets: [
          for (final ref in meme.sets)
            (
              id: ref.id,
              name: ref.name,
              count: meme.setSizes[ref.id] ?? 0,
              elsewhere: 0,
            ),
        ],
        weights: meme.weights,
      ),
    );
    if (weights != null) engine.add(SetMemeWeightsEvent(weights));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = memeSetShares(sizes: meme.setSizes, weights: meme.weights);
    final quiz = memeSetShares(sizes: meme.setSizes, weights: meme.quizWeights);
    final changed = !_same(meme.weights, meme.quizWeights);
    final number = theme.textTheme.bodyMedium?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Column(
      key: const ValueKey('meme-session-shares'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('Anteile der Meme-Sets'),
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: QuizmoSpace.xs),
        Text(
          changed
              ? context.tr(
                  'Geändert gegenüber dem Quiz. Gilt nur für diese Sitzung, ab der nächsten gezogenen Vorlage.',
                )
              : context.tr(
                  'Wie im Quiz. Eine Änderung gilt nur für diese Sitzung, ab der nächsten gezogenen Vorlage.',
                ),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: QuizmoSpace.sm),
        ExcludeSemantics(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(QuizmoRadius.sm),
            child: SizedBox(
              height: 12,
              child: Row(
                children: [
                  for (final (index, ref) in meme.sets.indexed)
                    if ((now[ref.id] ?? 0) > 0)
                      Expanded(
                        flex: math.max(1, (now[ref.id]! * 1000).round()),
                        child: ColoredBox(color: _colorOf(context, index)),
                      ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: QuizmoSpace.sm),
        for (final (index, ref) in meme.sets.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.xs),
            child: Row(
              children: [
                _Mark(color: _colorOf(context, index)),
                const SizedBox(width: QuizmoSpace.sm),
                Expanded(child: Text(ref.name)),
                Text(
                  changed
                      ? context.tr('{0} (im Quiz {1})', [
                          _percent(now[ref.id] ?? 0),
                          _percent(quiz[ref.id] ?? 0),
                        ])
                      : _percent(now[ref.id] ?? 0),
                  style: number,
                ),
              ],
            ),
          ),
        Wrap(
          spacing: QuizmoSpace.sm,
          children: [
            TextButton.icon(
              key: const ValueKey('meme-shares-edit'),
              onPressed: () => _edit(context),
              icon: const Icon(Icons.pie_chart_outline),
              label: Text(context.tr('Anteile bearbeiten …')),
            ),
            if (changed)
              TextButton(
                key: const ValueKey('meme-shares-restore'),
                onPressed: () =>
                    engine.add(SetMemeWeightsEvent(meme.quizWeights)),
                child: Text(context.tr('Vorgabe des Quiz wiederherstellen')),
              ),
          ],
        ),
      ],
    );
  }

  static bool _same(Map<String, int> a, Map<String, int> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
}

class _SharesDialog extends StatefulWidget {
  const _SharesDialog({required this.sets, required this.weights});

  final List<MemeShareSet> sets;
  final Map<String, int> weights;

  @override
  State<_SharesDialog> createState() => _SharesDialogState();
}

class _SharesDialogState extends State<_SharesDialog> {
  late Map<String, int> weights = widget.weights;

  @override
  Widget build(BuildContext context) => AlertDialog(
    content: SizedBox(
      width: 720,
      child: SingleChildScrollView(
        child: MemeSharesEditor(
          sets: widget.sets,
          weights: weights,
          onChanged: (next) => setState(() => weights = next),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('Abbrechen')),
      ),
      FilledButton(
        key: const ValueKey('meme-shares-apply'),
        style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
        onPressed: () => Navigator.pop(context, weights),
        child: Text(context.tr('Übernehmen')),
      ),
    ],
  );
}

class _Mark extends StatelessWidget {
  const _Mark({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
    ),
  );
}

class _PiePainter extends CustomPainter {
  const _PiePainter({required this.parts, required this.gap});

  final List<({double share, Color color})> parts;

  /// Colour of the lines between the parts.
  final Color gap;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.shortestSide * 0.24;
    final rect = Offset.zero & size;
    final ring = rect.deflate(width / 2);
    var start = -math.pi / 2;
    for (final part in parts) {
      final sweep = part.share * 2 * math.pi;
      canvas.drawArc(
        ring,
        start,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = part.color,
      );
      start += sweep;
    }
    if (parts.where((part) => part.share > 0).length < 2) return;
    final line = Paint()
      ..strokeWidth = 2
      ..color = gap;
    start = -math.pi / 2;
    for (final part in parts) {
      final direction = Offset(math.cos(start), math.sin(start));
      canvas.drawLine(
        rect.center + direction * (size.shortestSide / 2 - width),
        rect.center + direction * (size.shortestSide / 2),
        line,
      );
      start += part.share * 2 * math.pi;
    }
  }

  @override
  bool shouldRepaint(_PiePainter old) =>
      old.gap != gap ||
      old.parts.length != parts.length ||
      old.parts.indexed.any((entry) => entry.$2 != parts[entry.$1]);
}
