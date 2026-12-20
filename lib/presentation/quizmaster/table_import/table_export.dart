/// Exports questions as a CSV table in the format of the table import
/// (#105), after saying what the table cannot hold.
library;

import 'package:material_ui/material_ui.dart';

import '../../../core/data/export_names.dart';
import '../../../core/data/table/question_table_export.dart';
import '../../../core/data/table/table_file.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import 'table_import_page.dart';

/// Writes [questions] as `<stem>_<time>.csv` in the app language (German:
/// semicolons and decimal commas, as a German Excel expects). Questions the
/// table cannot hold, and what exported ones lose, are listed first; the
/// user may still cancel. Returns whether a file was saved.
Future<bool> exportQuestionsAsTable(
  BuildContext context,
  Iterable<TableQuestion> questions, {
  required String stem,
}) async {
  final german = tableSpeaksGerman(context);
  final title = context.tr('Als CSV-Tabelle exportieren');
  final export = exportQuestionTable(questions, german: german);
  if (export.skipped.isNotEmpty || export.reduced.isNotEmpty) {
    final proceed = await showDialog<bool>(
      context: context,
      builder: (_) => _ExportNotesDialog(export: export),
    );
    if (proceed != true) return false;
  }
  if (export.exported == 0) return false;
  final saved = await tableFileSaver(
    timestampedFileName(stem, '.csv'),
    encodeCsv(export.rows, delimiter: german ? ';' : ','),
    dialogTitle: title,
    mimeType: kCsvMimeType,
  );
  if (saved && context.mounted) tellTableSaved(context);
  return saved;
}

class _ExportNotesDialog extends StatelessWidget {
  const _ExportNotesDialog({required this.export});

  final TableExport export;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    List<Widget> notes(List<TableExportNote> notes) => [
      for (final note in notes)
        Padding(
          padding: const EdgeInsets.only(top: QuizmoSpace.xs),
          child: Text(
            '• ${note.title.replaceAll(RegExp(r'\s+'), ' ')}: '
            '${note.reasons.map((reason) => tableIssueText(context, reason)).join(', ')}',
          ),
        ),
    ];
    return AlertDialog(
      key: const ValueKey('table-export-notes'),
      title: Text(context.tr('Als CSV-Tabelle exportieren')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr('{0} Fragen werden exportiert.', [export.exported]),
                style: theme.textTheme.titleSmall,
              ),
              if (export.skipped.isNotEmpty) ...[
                const SizedBox(height: QuizmoSpace.md),
                Text(
                  context.tr(
                    '{0} Fragen passen nicht in die Tabelle und fehlen im Export:',
                    [export.skipped.length],
                  ),
                  style: theme.textTheme.titleSmall,
                ),
                ...notes(export.skipped),
              ],
              if (export.reduced.isNotEmpty) ...[
                const SizedBox(height: QuizmoSpace.md),
                Text(
                  context.tr(
                    '{0} Fragen verlieren Angaben, für die die Tabelle keine Spalte hat:',
                    [export.reduced.length],
                  ),
                  style: theme.textTheme.titleSmall,
                ),
                ...notes(export.reduced),
              ],
              const SizedBox(height: QuizmoSpace.md),
              Text(
                context.tr(
                  'Der vollständige Export ohne Verluste ist die Pool-Datei (.quizmo-pool.json).',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.tr('Abbrechen')),
        ),
        FilledButton(
          key: const ValueKey('table-export-confirm'),
          onPressed: export.exported == 0
              ? null
              : () => Navigator.pop(context, true),
          child: Text(context.tr('Exportieren')),
        ),
      ],
    );
  }
}
