/// The score / chip progress chart of a finished game (#77), shared by the
/// player final page, the host report, the preview and the TV end screen.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import 'elimination_label.dart';

/// Lines of every team (player) over the questions of [protocol], with a
/// range slider for the first and last question (unless [large]: the TV has
/// no input), a tooltip per question and labels at the line ends.
class ScoreProgressChart extends StatefulWidget {
  const ScoreProgressChart({
    required this.protocol,
    this.large = false,
    this.onRangeChanged,
    this.height,
    super.key,
  });

  final GameProtocol protocol;

  /// TV size: bigger type, no slider.
  final bool large;

  /// Receives the chosen range (first and last phase), e.g. for the PDF.
  final ValueChanged<(int, int)>? onRangeChanged;

  /// Height of the drawing; fills the parent when `null` and [large].
  final double? height;

  @override
  State<ScoreProgressChart> createState() => _ScoreProgressChartState();
}

class _ScoreProgressChartState extends State<ScoreProgressChart> {
  late RangeValues _range;
  int? _selected;

  List<ProgressSeries> get _series => widget.protocol.progress;
  int get _last => ScoreChartWindow.phaseCount(_series) - 1;

  @override
  void initState() {
    super.initState();
    _range = RangeValues(0, _last.toDouble());
  }

  @override
  void didUpdateWidget(ScoreProgressChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_range.end > _last) _range = RangeValues(0, _last.toDouble());
  }

  ScoreChartWindow get _window => ScoreChartWindow(
    _series,
    start: _range.start.round(),
    end: _range.end.round(),
  ).clamped();

  String _unit(BuildContext context) =>
      widget.protocol.usesChips ? context.tr('Chips') : context.tr('Punkte');

  @override
  Widget build(BuildContext context) {
    if (_series.isEmpty || _last < 1) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final window = _window;
    final scale = widget.large ? 2.0 : 1.0;
    final selected = _selected;
    final chart = LayoutBuilder(
      builder: (context, constraints) {
        final painter = _ChartPainter(
          window: window,
          textStyle: theme.textTheme.labelSmall!.copyWith(
            fontSize: 11 * scale,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          labelStyle: theme.textTheme.labelMedium!.copyWith(
            fontSize: 12 * scale,
            fontWeight: FontWeight.w700,
          ),
          gridColor: theme.colorScheme.outlineVariant,
          selected: selected,
          scale: scale,
        );
        void select(Offset position) {
          final phase = painter.phaseAt(position, constraints.biggest);
          if (phase != _selected) setState(() => _selected = phase);
        }

        return MouseRegion(
          onHover: (event) => select(event.localPosition),
          onExit: (_) => setState(() => _selected = null),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) => select(details.localPosition),
            onHorizontalDragUpdate: (details) => select(details.localPosition),
            child: Semantics(
              label: context.tr('Verlauf der {0} pro Frage', [_unit(context)]),
              child: CustomPaint(
                key: const ValueKey('score-chart-canvas'),
                size: constraints.biggest,
                painter: painter,
              ),
            ),
          ),
        );
      },
    );
    return Column(
      key: const ValueKey('score-progress-chart'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: widget.large ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Text(
          context.tr('Verlauf der {0}', [_unit(context)]),
          style: widget.large
              ? const TextStyle(fontSize: 40, fontWeight: FontWeight.w800)
              : theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        if (widget.large && widget.height == null)
          Expanded(child: chart)
        else
          SizedBox(height: widget.height ?? 260, child: chart),
        if (selected != null)
          _Tooltip(
            window: window,
            phase: selected,
            protocol: widget.protocol,
            large: widget.large,
          ),
        if (!widget.large && _last > 1) ...[
          RangeSlider(
            key: const ValueKey('score-chart-range'),
            values: _range,
            min: 0,
            max: _last.toDouble(),
            divisions: _last,
            labels: RangeLabels(
              _phaseLabel(context, _range.start.round()),
              _phaseLabel(context, _range.end.round()),
            ),
            onChanged: (values) {
              if (values.end - values.start < 1) return;
              setState(() {
                _range = values;
                _selected = null;
              });
              widget.onRangeChanged?.call((
                values.start.round(),
                values.end.round(),
              ));
            },
          ),
          Text(
            context.tr('Fragen {0} bis {1}', [
              _phaseLabel(context, window.start),
              _phaseLabel(context, window.end),
            ]),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 16 * scale,
          runSpacing: 4 * scale,
          children: [
            for (final series in _series)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.circle,
                    size: 12 * scale,
                    color: _colorOf(series, _series.indexOf(series)),
                  ),
                  SizedBox(width: 4 * scale),
                  Text(
                    [
                      '${series.name}: ${series.last ?? '–'}',
                      ?eliminatedAtLabel(context.tr, series.eliminatedAt),
                    ].join(' · '),
                    style: TextStyle(fontSize: 13 * scale),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  String _phaseLabel(BuildContext context, int phase) =>
      phase == 0 ? context.tr('Spielbeginn') : '$phase';
}

Color _colorOf(ProgressSeries series, int index) =>
    Color(series.colorValue ?? TeamColor.forIndex(index).argb);

class _Tooltip extends StatelessWidget {
  const _Tooltip({
    required this.window,
    required this.phase,
    required this.protocol,
    required this.large,
  });

  final ScoreChartWindow window;
  final int phase;
  final GameProtocol protocol;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final question = phase == 0
        ? null
        : protocol.questions.where((q) => q.number == phase).firstOrNull;
    final scale = large ? 2.0 : 1.0;
    return Card(
      key: const ValueKey('score-chart-tooltip'),
      child: Padding(
        padding: EdgeInsets.all(8 * scale),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              phase == 0
                  ? context.tr('Spielbeginn')
                  : context.tr('Frage {0}: {1}', [
                      phase,
                      markdownToPlain(question?.prompt ?? ''),
                    ]),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13 * scale,
              ),
            ),
            for (final (index, entry) in window.at(phase).indexed)
              if (entry.value != null)
                Text(
                  [
                    '${entry.series.name}: ${entry.value}',
                    if (entry.change case final change? when phase > 0)
                      '(${change > 0
                          ? '+'
                          : change == 0
                          ? '±'
                          : ''}$change)',
                  ].join(' '),
                  style: TextStyle(
                    fontSize: 13 * scale,
                    color: _colorOf(entry.series, index),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.window,
    required this.textStyle,
    required this.labelStyle,
    required this.gridColor,
    required this.selected,
    required this.scale,
  });

  final ScoreChartWindow window;
  final TextStyle textStyle;
  final TextStyle labelStyle;
  final Color gridColor;
  final int? selected;
  final double scale;

  static const _labelWidth = 110.0;

  Rect _plot(Size size) => Rect.fromLTRB(
    44 * scale,
    8 * scale,
    math.max(60 * scale, size.width - _labelWidth * scale),
    size.height - 22 * scale,
  );

  double _x(Rect plot, int phase) {
    final span = math.max(1, window.end - window.start);
    return plot.left + (phase - window.start) / span * plot.width;
  }

  /// The phase nearest to [position], or `null` outside the plot.
  int? phaseAt(Offset position, Size size) {
    final plot = _plot(size);
    if (position.dx < plot.left - 12 || position.dx > plot.right + 12) {
      return null;
    }
    final span = math.max(1, window.end - window.start);
    final phase =
        window.start + ((position.dx - plot.left) / plot.width * span).round();
    return phase.clamp(window.start, window.end);
  }

  TextPainter _text(String text, TextStyle style) => TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: _labelWidth * scale);

  @override
  void paint(Canvas canvas, Size size) {
    final plot = _plot(size);
    final axis = window.axis;
    double y(num value) => plot.bottom - axis.fraction(value) * plot.height;
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final tick in axis.ticks) {
      canvas.drawLine(
        Offset(plot.left, y(tick)),
        Offset(plot.right, y(tick)),
        grid,
      );
      final label = _text(
        '${tick is double ? tick.toStringAsFixed(1) : tick}',
        textStyle,
      );
      label.paint(
        canvas,
        Offset(plot.left - label.width - 6 * scale, y(tick) - label.height / 2),
      );
    }
    // Question numbers: at most about ten labels.
    final span = window.end - window.start;
    final every = math.max(1, (span / 10).ceil());
    for (var phase = window.start; phase <= window.end; phase++) {
      if ((phase - window.start) % every != 0 && phase != window.end) continue;
      final label = _text(phase == 0 ? '0' : '$phase', textStyle);
      label.paint(
        canvas,
        Offset(_x(plot, phase) - label.width / 2, plot.bottom + 4 * scale),
      );
    }
    if (selected case final phase?) {
      canvas.drawLine(
        Offset(_x(plot, phase), plot.top),
        Offset(_x(plot, phase), plot.bottom),
        grid..strokeWidth = 2 * scale,
      );
    }
    // Line end labels, pushed apart so that they never overlap.
    final ends = <({double y, TextPainter label, Color color})>[];
    for (final (index, series) in window.series.indexed) {
      final color = _colorOf(series, index);
      final line = Paint()
        ..color = color
        ..strokeWidth = 2.5 * scale
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round;
      final dot = Paint()..color = color;
      ChartPoint? lastPoint;
      for (final run in window.runsOf(series)) {
        final path = Path();
        for (final (i, point) in run.indexed) {
          final offset = Offset(_x(plot, point.phase), y(point.value));
          if (i == 0) {
            path.moveTo(offset.dx, offset.dy);
          } else {
            path.lineTo(offset.dx, offset.dy);
          }
          if (run.length == 1 || point.phase == selected) {
            canvas.drawCircle(offset, 3.5 * scale, dot);
          }
        }
        canvas.drawPath(path, line);
        lastPoint = run.last;
      }
      if (lastPoint != null) {
        ends.add((
          y: y(lastPoint.value),
          label: _text(
            '${series.name} ${lastPoint.value}',
            labelStyle.copyWith(color: color),
          ),
          color: color,
        ));
      }
    }
    ends.sort((a, b) => a.y.compareTo(b.y));
    var next = double.negativeInfinity;
    for (final end in ends) {
      final top = math.max(end.y - end.label.height / 2, next);
      end.label.paint(canvas, Offset(plot.right + 6 * scale, top));
      next = top + end.label.height;
    }
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.window.start != window.start ||
      old.window.end != window.end ||
      old.window.series != window.series ||
      old.selected != selected ||
      old.textStyle != textStyle;
}
