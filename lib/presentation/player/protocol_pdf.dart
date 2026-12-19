/// Human readable PDF of a finished game's protocol.
///
/// Loaded only through a deferred import from the final page, so the `pdf`
/// package never slows down joining. The PDF is built entirely in the player
/// from the protocol received at the end of the game, therefore it keeps
/// working after the host has closed the session.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/models/game_protocol.dart';
import '../../core/models/media_attachment.dart';
import '../../core/models/score_chart.dart';
import 'protocol_chart_pdf.dart';
import '../common/awards_view.dart';
import '../common/protocol_labels.dart';
import 'emoji_rasterizer.dart';
import '../common/elimination_label.dart';
import '../../core/models/markdown_text.dart';
import '../common/save_file.dart';

/// Matches emoji (incl. ZWJ sequences, flags and keycaps).
final _emoji = RegExp(
  // The analyzer does not know Unicode property escapes; they are valid with
  // `unicode: true` (covered by protocol_pdf_test.dart).
  // ignore: valid_regexps
  r'(?:\p{Regional_Indicator}{2}'
  r'|\p{Extended_Pictographic}(?:\u{FE0F}|\p{Emoji_Modifier})*'
  r'(?:\u{200D}\p{Extended_Pictographic}(?:\u{FE0F}|\p{Emoji_Modifier})*)*'
  r'|[0-9#*]\u{FE0F}?\u{20E3})',
  unicode: true,
);

/// Builds the PDF bytes of [protocol].
///
/// [emoji] renders an emoji to a colour PNG (browser only). Emoji it cannot
/// render are drawn with [emojiFont] (monochrome Noto Emoji) when given.
Future<Uint8List> buildProtocolPdf(
  GameProtocol protocol, {
  required Translate tr,
  required pw.Font regular,
  required pw.Font bold,
  Uint8List? Function(String emoji)? emoji,
  pw.Font? emojiFont,
  (int, int)? chartRange,
  int? accentColor,
  MediaAsset? logo,
}) {
  // The quiz design (#97): headings in the accent colour, logo on top.
  final accent = accentColor == null
      ? null
      : PdfColor.fromInt(0xFF000000 | accentColor);
  final logoImage = switch (logo) {
    MediaAsset(:final mimeType, :final bytes?)
        when mimeType == 'image/svg+xml' =>
      pw.SvgImage(svg: utf8.decode(bytes)),
    MediaAsset(:final mimeType, :final bytes?)
        when mimeType == 'image/png' || mimeType == 'image/jpeg' =>
      pw.Image(pw.MemoryImage(bytes)),
    // The pdf package cannot embed WebP; the protocol goes without logo.
    _ => null,
  };
  final fallback = [?emojiFont];
  final theme = pw.ThemeData.withFont(
    base: regular,
    bold: bold,
    fontFallback: fallback,
  );
  final base = pw.TextStyle(font: regular, fontSize: 10);
  final strong = pw.TextStyle(font: bold, fontSize: 10);

  pw.Widget text(String content, [pw.TextStyle? style]) {
    // Roboto has no arrows; an empty box would stand in their place.
    final value = content.replaceAll('→', '->');
    final textStyle = style ?? base;
    final size = textStyle.fontSize ?? 10;
    final spans = <pw.InlineSpan>[];
    var last = 0;
    for (final match in _emoji.allMatches(value)) {
      final glyph = match.group(0)!;
      final image = glyph.runes.length == 1 && glyph.runes.first < 0x2100
          ? null
          : emoji?.call(glyph);
      if (image == null) continue;
      if (match.start > last) {
        spans.add(pw.TextSpan(text: value.substring(last, match.start)));
      }
      spans.add(
        pw.WidgetSpan(
          child: pw.Image(pw.MemoryImage(image), height: size * 1.1),
          baseline: -size * 0.15,
        ),
      );
      last = match.end;
    }
    if (spans.isEmpty) return pw.Text(value, style: textStyle);
    if (last < value.length) {
      spans.add(pw.TextSpan(text: value.substring(last)));
    }
    return pw.RichText(
      text: pw.TextSpan(style: textStyle, children: spans),
    );
  }

  pw.Widget cell(String value, {bool header = false, pw.TextAlign? align}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: align == pw.TextAlign.right
            ? pw.Align(
                alignment: pw.Alignment.centerRight,
                child: text(value, header ? strong : base),
              )
            : text(value, header ? strong : base),
      );

  pw.Widget table(
    List<String> headers,
    List<List<String>> rows, {
    Map<int, pw.TableColumnWidth>? widths,
    Set<int> right = const {},
  }) => pw.Table(
    border: const pw.TableBorder(
      horizontalInside: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
      bottom: pw.BorderSide(color: PdfColors.grey400, width: 0.5),
    ),
    columnWidths: widths,
    children: [
      pw.TableRow(
        decoration: const pw.BoxDecoration(color: PdfColors.grey200),
        children: [
          for (final (index, header) in headers.indexed)
            cell(
              header,
              header: true,
              align: right.contains(index) ? pw.TextAlign.right : null,
            ),
        ],
      ),
      for (final row in rows)
        pw.TableRow(
          children: [
            for (final (index, value) in row.indexed)
              cell(
                value,
                align: right.contains(index) ? pw.TextAlign.right : null,
              ),
          ],
        ),
    ],
  );

  pw.Widget heading(String value) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
    child: text(value, pw.TextStyle(font: bold, fontSize: 14, color: accent)),
  );

  final unit = protocolUnit(protocol, tr);
  final document = pw.Document(
    title: protocol.title,
    subject: tr('Spielprotokoll'),
    creator: 'Quizmo',
    theme: theme,
  );
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      theme: theme,
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          tr('Seite {0} von {1}', [context.pageNumber, context.pagesCount]),
          style: pw.TextStyle(
            font: regular,
            fontSize: 8,
            color: PdfColors.grey600,
          ),
        ),
      ),
      build: (context) => [
        if (logoImage != null)
          pw.Align(
            alignment: pw.Alignment.centerLeft,
            child: pw.SizedBox(height: 40, child: logoImage),
          ),
        if (logoImage != null) pw.SizedBox(height: 8),
        text(
          protocol.title,
          pw.TextStyle(font: bold, fontSize: 20, color: accent),
        ),
        pw.SizedBox(height: 4),
        text(
          '${tr('Spielprotokoll')} · ${tr(protocolFormatKey(protocol.format))}'
          ' · ${protocolDateTime(protocol.generatedAtMicros)}',
          pw.TextStyle(font: regular, fontSize: 10, color: PdfColors.grey700),
        ),
        heading(tr('Platzierung')),
        table(
          [tr('Platz'), protocol.teamMode ? tr('Team') : tr('Spieler'), unit],
          [
            for (final standing in protocol.standings)
              [
                '${standing.place}.',
                [
                  standing.memberNames.isEmpty
                      ? standing.name
                      : '${standing.name} (${standing.memberNames.join(', ')})',
                  ?eliminatedAtLabel(tr, standing.eliminatedAt),
                ].join(' · '),
                '${standing.score}',
              ],
          ],
          widths: const {
            0: pw.FixedColumnWidth(44),
            1: pw.FlexColumnWidth(),
            2: pw.FixedColumnWidth(70),
          },
          right: const {2},
        ),
        if (protocol.awards.isNotEmpty) ...[
          heading(tr('Awards')),
          for (final award in protocol.awards)
            text(
              '${awardText(award, tr).title}: ${awardWinners(award)} '
              '(${awardText(award, tr).detail})',
            ),
        ],
        if (protocol.progress.isNotEmpty &&
            ScoreChartWindow.phaseCount(protocol.progress) > 1) ...[
          heading(tr('Verlauf der {0}', [unit])),
          protocolChart(
            switch (chartRange) {
              (final start, final end) => ScoreChartWindow(
                protocol.progress,
                start: start,
                end: end,
              ).clamped(),
              null => ScoreChartWindow.all(protocol.progress),
            },
            tr: tr,
            style: base,
          ),
        ],
        heading(tr('Fragen')),
        if (protocol.questions.isEmpty)
          text(tr('Es wurden keine Fragen gespielt.')),
        for (final question in protocol.questions) ...[
          pw.SizedBox(height: 8),
          text(
            '${question.number}. ${markdownToPlain(question.prompt)}',
            pw.TextStyle(font: bold, fontSize: 11),
          ),
          if (protocolQuestionTags(question, tr) case final tags
              when tags.isNotEmpty)
            text(
              tags.join(' · '),
              pw.TextStyle(
                font: regular,
                fontSize: 9,
                color: PdfColors.grey700,
              ),
            ),
          if (question.solution.isNotEmpty)
            text(
              tr('Lösung: {0}', [
                protocolValue(question, question.solution, tr),
              ]),
              strong,
            ),
          pw.SizedBox(height: 4),
          table(
            [tr('Spieler'), tr('Antwort'), tr('Ergebnis'), unit],
            [
              for (final answer in question.answers)
                [
                  answer.team == null
                      ? answer.player
                      : '${answer.player} (${answer.team})',
                  answer.answer == null
                      ? '—'
                      : protocolValue(question, answer.answer!, tr),
                  [
                    tr(protocolStatusKey(answer.status)),
                    if (answer.wager case final wager?)
                      tr('Einsatz: {0}', [wager]),
                    if (answer.adopted) tr('beim Ablauf übernommen'),
                    if (answer.practice) tr('Nur Übung'),
                  ].join(' · '),
                  answer.points == null ? '' : signed(answer.points!),
                ],
            ],
            widths: const {
              0: pw.FlexColumnWidth(2),
              1: pw.FlexColumnWidth(3),
              2: pw.FlexColumnWidth(2),
              3: pw.FixedColumnWidth(50),
            },
            right: const {3},
          ),
        ],
        if (protocol.rosterChanges.isNotEmpty) ...[
          heading(tr('Teams und Namen')),
          table(
            [tr('Zeit'), tr('Änderung'), tr('Von')],
            [
              for (final change in protocol.rosterChanges)
                [
                  protocolTime(change.atHostMicros),
                  rosterChangeLine(change, tr),
                  rosterChangeAuthor(change, tr),
                ],
            ],
            widths: const {
              0: pw.FixedColumnWidth(48),
              1: pw.FlexColumnWidth(5),
              2: pw.FlexColumnWidth(2),
            },
          ),
        ],
        heading(tr('Korrekturverlauf')),
        if (protocol.corrections.isEmpty)
          text(tr('Noch keine manuellen Korrekturen.'))
        else
          table(
            [
              tr('Zeit'),
              tr('Art'),
              tr('Ziel'),
              tr('Änderung'),
              tr('Begründung'),
            ],
            [
              for (final entry in protocol.corrections)
                [
                  protocolTime(entry.atMicros),
                  [
                    tr(protocolCorrectionKey(entry.kind)),
                    if (entry.isReversal) tr('Rücknahme'),
                    entry.question ?? tr('Ohne Bezug zu einer Frage'),
                  ].join('\n'),
                  entry.target,
                  '${protocolCorrectionChange(entry, tr, arrow: '->')}'
                      '${entry.delta == null ? '' : ' (${signed(entry.delta!)})'}',
                  entry.reason ?? '',
                ],
            ],
            widths: const {
              0: pw.FixedColumnWidth(48),
              1: pw.FlexColumnWidth(3),
              2: pw.FlexColumnWidth(2),
              3: pw.FlexColumnWidth(2),
              4: pw.FlexColumnWidth(3),
            },
          ),
      ],
    ),
  );
  return document.save();
}

/// Builds the PDF with the bundled fonts and offers it as a download.
///
/// Returns `false` when the user cancelled the save dialog.
Future<bool> downloadProtocolPdf(
  GameProtocol protocol,
  Translate tr, {
  (int, int)? chartRange,
  int? accentColor,
  MediaAsset? logo,
}) async {
  final regular = pw.Font.ttf(
    await rootBundle.load('assets/fonts/protocol/Roboto-Regular.ttf'),
  );
  final bold = pw.Font.ttf(
    await rootBundle.load('assets/fonts/protocol/Roboto-Bold.ttf'),
  );
  final emojiFont = pw.Font.ttf(
    await rootBundle.load('assets/fonts/protocol/NotoEmoji-Regular.ttf'),
  );
  final bytes = await buildProtocolPdf(
    protocol,
    tr: tr,
    regular: regular,
    bold: bold,
    emoji: rasterizeEmoji,
    emojiFont: emojiFont,
    chartRange: chartRange,
    accentColor: accentColor,
    logo: logo,
  );
  return saveFile(
    protocolFileName(protocol),
    bytes,
    mimeType: 'application/pdf',
    dialogTitle: tr('Protokoll als PDF speichern'),
  );
}

/// File name of the protocol PDF, e.g. `Quizabend-protokoll.pdf`.
String protocolFileName(GameProtocol protocol) {
  final stem = protocol.title.trim().replaceAll(
    RegExp('[^a-zA-Z0-9äöüÄÖÜß_-]+'),
    '-',
  );
  return '${stem.isEmpty ? 'quiz' : stem}-protokoll.pdf';
}
