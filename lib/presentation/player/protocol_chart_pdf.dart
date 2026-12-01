/// The progress chart (#77) as vector graphics for the protocol PDF.
library;

import 'dart:math' as math;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/models/score_chart.dart';
import '../../core/models/team_color.dart';
import '../common/protocol_labels.dart';

/// Draws [window] in a box of [width] × [height] points: grid with value and
/// question labels, one line per series (gaps stay open) and a legend with
/// the last value of every series.
pw.Widget protocolChart(
  ScoreChartWindow window, {
  required Translate tr,
  required pw.TextStyle style,
  double width = 515,
  double height = 220,
}) {
  final axis = window.axis;
  const left = 40.0;
  const right = 8.0;
  const top = 6.0;
  const bottom = 16.0;
  final plotWidth = width - left - right;
  final plotHeight = height - top - bottom;
  final span = math.max(1, window.end - window.start);
  double x(int phase) => left + (phase - window.start) / span * plotWidth;
  // Distance from the top of the box.
  double y(num value) => top + (1 - axis.fraction(value)) * plotHeight;
  PdfColor colorOf(ProgressSeries series, int index) =>
      PdfColor.fromInt(series.colorValue ?? TeamColor.forIndex(index).argb);
  final small = style.copyWith(fontSize: 7, color: PdfColors.grey700);
  final every = math.max(1, (span / 12).ceil());

  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.SizedBox(
        width: width,
        height: height,
        child: pw.Stack(
          children: [
            pw.CustomPaint(
              size: PdfPoint(width, height),
              painter: (canvas, size) {
                // PDF coordinates start at the bottom.
                double flip(double fromTop) => size.y - fromTop;
                canvas
                  ..setStrokeColor(PdfColors.grey300)
                  ..setLineWidth(0.5);
                for (final tick in axis.ticks) {
                  canvas
                    ..moveTo(left, flip(y(tick)))
                    ..lineTo(left + plotWidth, flip(y(tick)))
                    ..strokePath();
                }
                for (final (index, series) in window.series.indexed) {
                  canvas
                    ..setStrokeColor(colorOf(series, index))
                    ..setLineWidth(1.4);
                  for (final run in window.runsOf(series)) {
                    for (final (i, point) in run.indexed) {
                      final px = x(point.phase);
                      final py = flip(y(point.value));
                      if (i == 0) {
                        canvas.moveTo(px, py);
                      } else {
                        canvas.lineTo(px, py);
                      }
                    }
                    if (run.length == 1) {
                      canvas
                        ..setFillColor(colorOf(series, index))
                        ..drawEllipse(
                          x(run.single.phase),
                          flip(y(run.single.value)),
                          1.5,
                          1.5,
                        )
                        ..fillPath();
                    } else {
                      canvas.strokePath();
                    }
                  }
                }
              },
            ),
            for (final tick in axis.ticks)
              pw.Positioned(
                left: 0,
                top: y(tick) - 4,
                child: pw.SizedBox(
                  width: left - 4,
                  child: pw.Text(
                    '${tick is double ? tick.toStringAsFixed(1) : tick}',
                    style: small,
                    textAlign: pw.TextAlign.right,
                  ),
                ),
              ),
            for (var phase = window.start; phase <= window.end; phase++)
              if ((phase - window.start) % every == 0 || phase == window.end)
                pw.Positioned(
                  left: x(phase) - 8,
                  top: height - bottom + 3,
                  child: pw.SizedBox(
                    width: 16,
                    child: pw.Text(
                      '$phase',
                      style: small,
                      textAlign: pw.TextAlign.center,
                    ),
                  ),
                ),
          ],
        ),
      ),
      pw.SizedBox(height: 4),
      pw.Text(
        tr('Fragen {0} bis {1}', [
          window.start == 0 ? tr('Spielbeginn') : window.start,
          window.end,
        ]),
        style: small,
      ),
      pw.SizedBox(height: 4),
      pw.Wrap(
        spacing: 10,
        runSpacing: 2,
        children: [
          for (final (index, series) in window.series.indexed)
            pw.Row(
              mainAxisSize: pw.MainAxisSize.min,
              children: [
                pw.Container(
                  width: 8,
                  height: 8,
                  decoration: pw.BoxDecoration(
                    color: colorOf(series, index),
                    shape: pw.BoxShape.circle,
                  ),
                ),
                pw.SizedBox(width: 3),
                pw.Text(
                  '${series.name}: ${series.values.sublist(0, math.min(series.values.length, window.end + 1)).lastWhere((v) => v != null, orElse: () => null) ?? '–'}',
                  style: style.copyWith(fontSize: 8),
                ),
              ],
            ),
        ],
      ),
    ],
  );
}
