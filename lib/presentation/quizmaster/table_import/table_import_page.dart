/// The table import assistant (#105): pick a CSV or Excel file, check which
/// column is what, look at every row with its errors and take over the valid
/// ones. Nothing is stored here: the page hands the chosen rows back, and
/// closing it leaves pool and quiz untouched.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/data/background.dart';
import '../../../core/data/table/question_table.dart';
import '../../../core/data/table/question_table_export.dart';
import '../../../core/data/table/table_file.dart';
import '../../../core/models/models.dart';
import '../../common/adaptive_layout.dart';
import '../../common/progress_dialog.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import '../editor/quiz_file_transfer.dart';
import '../editor/selection_dropdown.dart';

/// A picked table file whose bytes are read when asked.
typedef PickedTable = ({String name, Future<Uint8List> Function() read});

/// Opens the file picker for a table (replaced in tests).
Future<PickedTable?> Function(String dialogTitle) tableFilePicker =
    (dialogTitle) => pickTableFile(dialogTitle: dialogTitle);

/// Saves or downloads a table file (replaced in tests).
Future<bool> Function(
  String fileName,
  Uint8List bytes, {
  required String dialogTitle,
  required String mimeType,
})
tableFileSaver = exportBytesFile;

const kCsvMimeType = 'text/csv';
const kXlsxMimeType =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

/// Whether the app speaks German here: decides the words of templates and
/// exports and how numbers of an Excel sheet are written.
/// Without the app's localizations the texts stay in their German source.
bool tableSpeaksGerman(BuildContext context) =>
    (Localizations.of<AppLocalizations>(
          context,
          AppLocalizations,
        )?.locale.languageCode ??
        'de') ==
    'de';

/// [issue] in the app language.
String tableIssueText(BuildContext context, TableIssue issue) =>
    context.tr(issue.message, [
      for (final argument in issue.arguments)
        switch (argument) {
          TableField(:final german) => context.tr(german),
          TableKind(:final german) => context.tr(german),
          _ => argument,
        },
    ]);

/// Tells that a table was saved or downloaded.
void tellTableSaved(BuildContext context) =>
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(context.tr('Tabelle gespeichert.'))));

/// Saves the template in the app language, as CSV or as a workbook.
/// Returns `false` on cancel.
Future<bool> saveQuestionTableTemplate(
  BuildContext context, {
  required bool xlsx,
}) async {
  final german = tableSpeaksGerman(context);
  final rows = questionTableTemplate(german: german);
  final stem = german
      ? 'quizmo-fragen-vorlage-v$kQuestionTableVersion'
      : 'quizmo-questions-template-v$kQuestionTableVersion';
  final saved = await tableFileSaver(
    xlsx ? '$stem.xlsx' : '$stem.csv',
    xlsx
        ? encodeXlsx(
            tableTextCells(rows),
            sheetName: german ? 'Fragen' : 'Questions',
          )
        // What the Excel of each language opens without questions.
        : encodeCsv(rows, delimiter: german ? ';' : ','),
    dialogTitle: context.tr('Tabellenvorlage speichern'),
    mimeType: xlsx ? kXlsxMimeType : kCsvMimeType,
  );
  if (saved && context.mounted) tellTableSaved(context);
  return saved;
}

/// What the assistant hands back: the rows to take over.
final class TableImportResult {
  const TableImportResult(this.rows, this.fileName);
  final List<TableImportRow> rows;
  final String fileName;
}

/// Opens the assistant. [existing] are the questions already at the
/// destination (duplicates are marked); with [intoQuiz] tags and difficulty
/// are not taken over, with [snowflake] solutions neither. `null` when the
/// user leaves without importing.
Future<TableImportResult?> showTableImport(
  BuildContext context, {
  required Iterable<Question> existing,
  bool intoQuiz = false,
  bool snowflake = false,
}) => Navigator.of(context).push<TableImportResult>(
  MaterialPageRoute(
    builder: (_) => TableImportPage(
      existing: existing.toList(growable: false),
      intoQuiz: intoQuiz,
      snowflake: snowflake,
    ),
  ),
);

enum _RowFilter { all, errors, fresh, duplicates }

class TableImportPage extends StatefulWidget {
  const TableImportPage({
    required this.existing,
    this.intoQuiz = false,
    this.snowflake = false,
    super.key,
  });

  final List<Question> existing;
  final bool intoQuiz;
  final bool snowflake;

  @override
  State<TableImportPage> createState() => _TableImportPageState();
}

class _TableImportPageState extends State<TableImportPage> {
  String? _fileName;
  Uint8List? _bytes;
  TableSheet? _sheet;
  TableFileException? _fileError;
  TableMapping _mapping = const TableMapping();
  TableImport? _import;
  bool _checking = false;
  bool _includeDuplicates = false;
  _RowFilter _filter = _RowFilter.all;
  int _run = 0;

  /// Signatures of the questions at the destination. Only questions without
  /// media or hints can equal a row of a table.
  late final Set<String> _existing = {
    for (final question in widget.existing)
      if (question.media.isEmpty &&
          question.solutionMedia.isEmpty &&
          question.hints.isEmpty)
        QuestionPool.contentSignature(question),
  };

  // Static, so the closures capture nothing but their arguments (they may
  // run in another isolate).
  static Future<TableSheet> _read(Uint8List bytes, String? delimiter) =>
      runInBackground(() => readTableFile(bytes, delimiter: delimiter));

  static Future<TableImport> _convert(
    TableSheet sheet,
    TableMapping mapping, {
    required bool german,
    required Set<String> existing,
    required bool snowflake,
    required bool poolMetadata,
  }) => runInBackground(
    () => convertTable(
      sheet,
      mapping,
      german: german,
      existing: existing,
      snowflake: snowflake,
      poolMetadata: poolMetadata,
    ),
  );

  Future<void> _pick() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final file = await tableFilePicker(
        context.tr('Tabelle wählen (CSV oder Excel)'),
      );
      if (file == null || !mounted) return;
      final bytes = await runWithProgress(
        context,
        title: context.tr('Tabelle wird gelesen'),
        work: (step) {
          step('Datei wird gelesen');
          return file.read();
        },
      );
      if (!mounted) return;
      _fileName = file.name;
      _bytes = bytes;
      await _load(null, detect: true);
    } on Object catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  /// Reads the picked bytes, with [delimiter] or the detected separator.
  Future<void> _load(String? delimiter, {required bool detect}) async {
    final bytes = _bytes;
    if (bytes == null) return;
    try {
      final sheet = await runWithProgress(
        context,
        title: context.tr('Tabelle wird gelesen'),
        work: (step) {
          step('Fragen werden geprüft');
          return _read(bytes, delimiter);
        },
      );
      if (!mounted) return;
      setState(() {
        _sheet = sheet;
        _fileError = null;
        final detected = detectMapping(sheet);
        _mapping = detect
            ? detected
            : detected.copyWith(
                hasHeader: _mapping.hasHeader,
                fixedKind: _mapping.fixedKind,
              );
        _filter = _RowFilter.all;
      });
      await _check();
    } on TableFileException catch (error) {
      if (!mounted) return;
      setState(() {
        _sheet = null;
        _import = null;
        _fileError = error;
      });
    }
  }

  /// Checks every row again with the current mapping.
  Future<void> _check() async {
    final sheet = _sheet;
    if (sheet == null) return;
    final run = ++_run;
    setState(() => _checking = true);
    final import = await _convert(
      sheet,
      _mapping,
      german: tableSpeaksGerman(context),
      existing: _existing,
      snowflake: widget.snowflake,
      poolMetadata: !widget.intoQuiz,
    );
    if (!mounted || run != _run) return;
    setState(() {
      _import = import;
      _checking = false;
    });
  }

  void _setMapping(TableMapping mapping) {
    setState(() => _mapping = mapping);
    unawaited(_check());
  }

  Future<void> _template({required bool xlsx}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await saveQuestionTableTemplate(context, xlsx: xlsx);
    } on Object catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  List<TableImportRow> get _chosen =>
      _import?.chosen(includeDuplicates: _includeDuplicates) ?? const [];

  @override
  Widget build(BuildContext context) {
    final sheet = _sheet;
    final chosen = _chosen;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Fragen aus Tabelle importieren'))),
      bottomNavigationBar: sheet == null
          ? null
          : _ActionBar(
              count: chosen.length,
              enabled: !_checking && chosen.isNotEmpty,
              onCancel: () => Navigator.pop(context),
              onImport: () => Navigator.pop(
                context,
                TableImportResult(chosen, _fileName ?? ''),
              ),
            ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final side = ((constraints.maxWidth - 960) / 2).clamp(
            QuizmoSpace.lg,
            double.infinity,
          );
          final padding = EdgeInsets.symmetric(horizontal: side);
          if (sheet == null) {
            return ListView(
              padding: padding.copyWith(
                top: QuizmoSpace.lg,
                bottom: QuizmoSpace.xl,
              ),
              children: [
                _StartCard(
                  error: _fileError,
                  fileName: _fileName,
                  onPick: _pick,
                  onTemplate: _template,
                ),
              ],
            );
          }
          final import = _import;
          final rows = [
            for (final row in import?.rows ?? const <TableImportRow>[])
              if (switch (_filter) {
                _RowFilter.all => true,
                _RowFilter.errors => !row.isValid,
                _RowFilter.fresh => row.isValid && row.duplicate == null,
                _RowFilter.duplicates => row.isValid && row.duplicate != null,
              })
                row,
          ];
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: padding.copyWith(top: QuizmoSpace.lg),
                sliver: SliverList.list(
                  children: [
                    _FileCard(
                      fileName: _fileName ?? '',
                      sheet: sheet,
                      mapping: _mapping,
                      onPick: _pick,
                      onDelimiter: (delimiter) =>
                          _load(delimiter, detect: false),
                      onHeader: (value) =>
                          _setMapping(_mapping.copyWith(hasHeader: value)),
                    ),
                    const SizedBox(height: QuizmoSpace.md),
                    _MappingCard(
                      sheet: sheet,
                      mapping: _mapping,
                      onChanged: _setMapping,
                    ),
                    const SizedBox(height: QuizmoSpace.md),
                    if (import != null && _mapping.problems.isEmpty)
                      _Summary(
                        import: import,
                        sheet: sheet,
                        intoQuiz: widget.intoQuiz,
                        includeDuplicates: _includeDuplicates,
                        onIncludeDuplicates: (value) =>
                            setState(() => _includeDuplicates = value),
                        filter: _filter,
                        onFilter: (filter) => setState(() => _filter = filter),
                        checking: _checking,
                      ),
                  ],
                ),
              ),
              if (_mapping.problems.isEmpty)
                SliverPadding(
                  padding: padding.copyWith(bottom: QuizmoSpace.xl),
                  sliver: SliverList.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, index) => _RowTile(
                      row: rows[index],
                      intoQuiz: widget.intoQuiz,
                      included:
                          rows[index].isValid &&
                          (_includeDuplicates ||
                              rows[index].duplicate == null),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// The first screen: what the assistant does, the template and the picker.
class _StartCard extends StatelessWidget {
  const _StartCard({
    required this.error,
    required this.fileName,
    required this.onPick,
    required this.onTemplate,
  });

  final TableFileException? error;
  final String? fileName;
  final VoidCallback onPick;
  final void Function({required bool xlsx}) onTemplate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PanelCard(
      title: context.tr('Tabelle wählen'),
      icon: Icons.table_view_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(
              'Importiert Multiple Choice, Mehrfachauswahl, Wahr/Falsch, Kurzantwort, Schätzfragen und Sortierfragen aus einer CSV-Datei oder Excel-Arbeitsmappe (.xlsx). Jede Zeile ist eine Frage. Vor dem Import siehst du jede Zeile mit ihren Fehlern; gespeichert wird erst, wenn du importierst.',
            ),
          ),
          if (error case final error?) ...[
            const SizedBox(height: QuizmoSpace.md),
            _Notice(
              key: const ValueKey('table-file-error'),
              icon: Icons.error_outline,
              color: theme.colorScheme.error,
              live: true,
              text:
                  '${fileName ?? ''}: ${context.tr(error.message, error.arguments)}',
            ),
          ],
          const SizedBox(height: QuizmoSpace.lg),
          Wrap(
            spacing: QuizmoSpace.md,
            runSpacing: QuizmoSpace.sm,
            children: [
              FilledButton.icon(
                key: const ValueKey('table-pick'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: onPick,
                icon: const Icon(Icons.file_open_outlined),
                label: Text(context.tr('Datei wählen')),
              ),
              OutlinedButton.icon(
                key: const ValueKey('table-template-csv'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: () => onTemplate(xlsx: false),
                icon: const Icon(Icons.download_outlined),
                label: Text(context.tr('Vorlage als CSV')),
              ),
              OutlinedButton.icon(
                key: const ValueKey('table-template-xlsx'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: () => onTemplate(xlsx: true),
                icon: const Icon(Icons.download_outlined),
                label: Text(context.tr('Vorlage als Excel-Datei')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A line with an icon: a notice never speaks through colour alone.
class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.text,
    this.color,
    this.live = false,
    super.key,
  });

  final IconData icon;
  final String text;
  final Color? color;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = color ?? theme.colorScheme.onSurfaceVariant;
    return Semantics(
      liveRegion: live,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(child: Icon(icon, size: 20, color: tone)),
            const SizedBox(width: QuizmoSpace.sm),
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.bodyMedium?.copyWith(color: tone),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _delimiterName(String delimiter) => switch (delimiter) {
  ';' => 'Semikolon',
  ',' => 'Komma',
  '\t' => 'Tabulator',
  '|' => 'Senkrechter Strich',
  _ => delimiter,
};

/// What was read: file, format, encoding, separator, header row.
class _FileCard extends StatelessWidget {
  const _FileCard({
    required this.fileName,
    required this.sheet,
    required this.mapping,
    required this.onPick,
    required this.onDelimiter,
    required this.onHeader,
  });

  final String fileName;
  final TableSheet sheet;
  final TableMapping mapping;
  final VoidCallback onPick;
  final ValueChanged<String> onDelimiter;
  final ValueChanged<bool> onHeader;

  @override
  Widget build(BuildContext context) {
    final colors = QuizmoColors.of(context);
    final facts = switch (sheet.source) {
      TableSource.xlsx => context.tr('Excel-Arbeitsmappe, Blatt „{0}“', [
        sheet.sheetName ?? '1',
      ]),
      TableSource.csv => context.tr('CSV-Datei, Zeichensatz {0}', [
        context.tr(sheet.encoding?.label ?? 'UTF-8'),
      ]),
    };
    return PanelCard(
      title: context.tr('Datei'),
      icon: Icons.description_outlined,
      trailing: TextButton.icon(
        key: const ValueKey('table-pick-other'),
        onPressed: onPick,
        icon: const Icon(Icons.file_open_outlined),
        label: Text(context.tr('Andere Datei')),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$fileName · $facts',
            key: const ValueKey('table-file-facts'),
          ),
          if (sheet.encoding == TableEncoding.windows1252)
            _Notice(
              key: const ValueKey('table-encoding-notice'),
              icon: Icons.warning_amber_outlined,
              color: colors.warning,
              text: context.tr(
                'Die Datei ist nicht in UTF-8 gespeichert und wurde als Windows-1252 gelesen (das schreibt Excel als „CSV“). Bitte prüfe die Umlaute in der Vorschau; stimmen sie nicht, speichere die Datei als „CSV UTF-8“ oder als .xlsx.',
              ),
            ),
          if (sheet.sheetCount > 1)
            _Notice(
              icon: Icons.info_outline,
              text: context.tr(
                'Die Arbeitsmappe hat {0} Blätter. Gelesen wird nur das erste.',
                [sheet.sheetCount],
              ),
            ),
          if (sheet.emptyRows > 0)
            _Notice(
              icon: Icons.info_outline,
              text: context.tr('{0} leere Zeilen wurden übersprungen.', [
                sheet.emptyRows,
              ]),
            ),
          const SizedBox(height: QuizmoSpace.sm),
          Wrap(
            spacing: QuizmoSpace.lg,
            runSpacing: QuizmoSpace.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (sheet.source == TableSource.csv)
                SizedBox(
                  width: 240,
                  child: SelectionDropdown<String>(
                    key: const ValueKey('table-delimiter'),
                    label: context.tr('Trennzeichen'),
                    value: sheet.delimiter,
                    items: [
                      for (final delimiter in kCsvDelimiters)
                        DropdownMenuItem(
                          value: delimiter,
                          child: Text(context.tr(_delimiterName(delimiter))),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null && value != sheet.delimiter) {
                        onDelimiter(value);
                      }
                    },
                  ),
                ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: SwitchListTile(
                  key: const ValueKey('table-has-header'),
                  contentPadding: EdgeInsets.zero,
                  value: mapping.hasHeader,
                  onChanged: onHeader,
                  title: Text(
                    context.tr('Die erste Zeile enthält die Spaltennamen'),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Which column of the file is which field.
class _MappingCard extends StatelessWidget {
  const _MappingCard({
    required this.sheet,
    required this.mapping,
    required this.onChanged,
  });

  final TableSheet sheet;
  final TableMapping mapping;
  final ValueChanged<TableMapping> onChanged;

  /// `B · Frage`: the letter and what stands in the first row.
  String _columnName(BuildContext context, int column) {
    final letters = columnLetters(column);
    final first = sheet.rows.isEmpty ? TextCell.empty : sheet.rows.first[column];
    final sample = switch (first) {
      TextCell(:final text) => restoreCell(text.trim()),
      NumberCell(:final value) => '$value',
      BoolCell(:final value) => '$value',
      UnreadableCell(:final raw) => raw,
    }.replaceAll(RegExp(r'\s+'), ' ');
    final short = sample.length > 28 ? '${sample.substring(0, 27)}…' : sample;
    return short.isEmpty
        ? context.tr('Spalte {0}', [letters])
        : context.tr('Spalte {0} · {1}', [letters, short]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final columns = sheet.columnCount;
    final used = mapping.columns.values.toSet();
    final unused = [
      for (var column = 0; column < columns; column++)
        if (!used.contains(column) &&
            sheet.rows.any((row) => !row[column].isEmpty))
          column,
    ];
    return PanelCard(
      title: context.tr('Spalten zuordnen'),
      icon: Icons.view_column_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(
              'Erkannte Spalten sind zugeordnet. Prüfe die Zuordnung und ändere sie, wenn deine Tabelle andere Spalten hat. Nicht zugeordnete Spalten werden nicht importiert.',
            ),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: QuizmoSpace.md),
          Wrap(
            spacing: QuizmoSpace.md,
            runSpacing: QuizmoSpace.md,
            children: [
              for (final field in TableField.values)
                SizedBox(
                  width: 296,
                  child: SelectionDropdown<int>(
                    key: ValueKey('table-map-${field.name}'),
                    label: context.tr(field.german),
                    value: mapping.columns[field] ?? -1,
                    items: [
                      DropdownMenuItem(
                        value: -1,
                        child: Text(context.tr('Nicht in der Datei')),
                      ),
                      for (var column = 0; column < columns; column++)
                        DropdownMenuItem(
                          value: column,
                          child: Text(
                            _columnName(context, column),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) => onChanged(
                      mapping.assign(
                        field,
                        value == null || value < 0 ? null : value,
                      ),
                    ),
                  ),
                ),
              if (!mapping.columns.containsKey(TableField.type))
                SizedBox(
                  width: 296,
                  child: SelectionDropdown<int>(
                    key: const ValueKey('table-fixed-kind'),
                    label: context.tr('Typ für alle Zeilen'),
                    value: mapping.fixedKind?.index ?? -1,
                    items: [
                      DropdownMenuItem(
                        value: -1,
                        child: Text(context.tr('Nicht festgelegt')),
                      ),
                      for (final kind in TableKind.values)
                        DropdownMenuItem(
                          value: kind.index,
                          child: Text(context.tr(kind.german)),
                        ),
                    ],
                    onChanged: (value) => onChanged(
                      mapping.copyWith(
                        fixedKind: value == null || value < 0
                            ? null
                            : TableKind.values[value],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          for (final (index, problem) in mapping.problems.indexed)
            _Notice(
              key: ValueKey('table-mapping-problem-$index'),
              icon: Icons.error_outline,
              color: theme.colorScheme.error,
              live: true,
              text: tableIssueText(context, problem),
            ),
          if (unused.isNotEmpty)
            _Notice(
              key: const ValueKey('table-unused-columns'),
              icon: Icons.info_outline,
              text: context.tr('Nicht zugeordnet und nicht importiert: {0}', [
                unused.map((column) => _columnName(context, column)).join(', '),
              ]),
            ),
        ],
      ),
    );
  }
}

/// How many rows are taken over, and the filters of the preview.
class _Summary extends StatelessWidget {
  const _Summary({
    required this.import,
    required this.sheet,
    required this.intoQuiz,
    required this.includeDuplicates,
    required this.onIncludeDuplicates,
    required this.filter,
    required this.onFilter,
    required this.checking,
  });

  final TableImport import;
  final TableSheet sheet;
  final bool intoQuiz;
  final bool includeDuplicates;
  final ValueChanged<bool> onIncludeDuplicates;
  final _RowFilter filter;
  final ValueChanged<_RowFilter> onFilter;
  final bool checking;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = import.rows.length;
    final taken = import.newCount + (includeDuplicates ? import.duplicateCount : 0);
    final summary = [
      context.tr('{0} von {1} Zeilen werden importiert.', [taken, total]),
      if (import.errorCount > 0)
        context.tr(
          '{0} Zeilen haben Fehler und werden nicht importiert.',
          [import.errorCount],
        ),
      if (import.duplicateCount > 0 && !includeDuplicates)
        context.tr('{0} Duplikate werden übersprungen.', [
          import.duplicateCount,
        ]),
    ].join(' ');
    Widget chip(_RowFilter value, String label, int count, IconData icon) =>
        ChoiceChip(
          key: ValueKey('table-filter-${value.name}'),
          avatar: Icon(icon, size: 18),
          label: Text(context.tr(label, [count])),
          selected: filter == value,
          onSelected: (_) => onFilter(value),
        );
    return PanelCard(
      title: context.tr('Vorschau'),
      icon: Icons.fact_check_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              summary,
              key: const ValueKey('table-summary'),
              style: theme.textTheme.titleSmall,
            ),
          ),
          if (checking) ...[
            const SizedBox(height: QuizmoSpace.sm),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: QuizmoSpace.sm),
          Wrap(
            spacing: QuizmoSpace.sm,
            runSpacing: QuizmoSpace.xs,
            children: [
              chip(_RowFilter.all, 'Alle ({0})', total, Icons.list),
              chip(
                _RowFilter.errors,
                'Fehler ({0})',
                import.errorCount,
                Icons.error_outline,
              ),
              chip(
                _RowFilter.fresh,
                'Neu ({0})',
                import.newCount,
                Icons.check_circle_outline,
              ),
              chip(
                _RowFilter.duplicates,
                'Duplikate ({0})',
                import.duplicateCount,
                Icons.content_copy,
              ),
            ],
          ),
          if (import.duplicateCount > 0)
            CheckboxListTile(
              key: const ValueKey('table-include-duplicates'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: includeDuplicates,
              onChanged: (value) => onIncludeDuplicates(value ?? false),
              title: Text(context.tr('Duplikate trotzdem importieren')),
              subtitle: Text(
                context.tr(
                  intoQuiz
                      ? 'Duplikate sind Fragen, die mit gleichem Inhalt schon im Quiz oder weiter oben in der Datei stehen.'
                      : 'Duplikate sind Fragen, die mit gleichem Inhalt schon im Fragenpool oder weiter oben in der Datei stehen.',
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One row of the preview: its number, what it becomes, and what is wrong.
/// The state stands as a word next to its icon, never as a colour alone.
class _RowTile extends StatelessWidget {
  const _RowTile({
    required this.row,
    required this.intoQuiz,
    required this.included,
  });

  final TableImportRow row;
  final bool intoQuiz;
  final bool included;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    final (icon, label, tone) = !row.isValid
        ? (Icons.error_outline, 'Fehler', scheme.error)
        : row.duplicate != null
        ? (Icons.content_copy, 'Duplikat', colors.warning)
        : (Icons.check_circle_outline, 'Gültig', colors.success);
    final question = row.question;
    final title = row.title.replaceAll(RegExp(r'\s+'), ' ');
    return MergeSemantics(
      child: Padding(
        key: ValueKey('table-row-${row.number}'),
        padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.sm),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: scheme.outlineVariant),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(child: Icon(icon, color: tone)),
                const SizedBox(width: QuizmoSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        [
                          context.tr('Zeile {0}', [row.number]),
                          context.tr(label),
                          if (row.kind case final kind?) context.tr(kind.german),
                          if (row.isValid && !included)
                            context.tr('wird nicht importiert'),
                        ].join(' · '),
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: tone,
                        ),
                      ),
                      if (title.isNotEmpty)
                        Text(
                          title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge,
                        ),
                      if (question != null && question.hasSolution)
                        Text(
                          context.tr('Lösung: {0}', [
                            context.tr(question.solutionLabel),
                          ]),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      if (row.tags.isNotEmpty || row.difficulty != null)
                        Text(
                          [
                            if (row.difficulty case final difficulty?)
                              context.tr(difficulty.labelKey),
                            ...row.tags,
                          ].join(' · '),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      for (final error in row.errors)
                        _Notice(
                          icon: Icons.error_outline,
                          color: scheme.error,
                          text: tableIssueText(context, error),
                        ),
                      if (row.isValid)
                        switch (row.duplicate) {
                          TableDuplicate.existing => _Notice(
                            icon: Icons.content_copy,
                            text: context.tr(
                              intoQuiz
                                  ? 'Diese Frage steht mit gleichem Inhalt schon im Quiz.'
                                  : 'Diese Frage steht mit gleichem Inhalt schon im Fragenpool.',
                            ),
                          ),
                          TableDuplicate.earlierRow => _Notice(
                            icon: Icons.content_copy,
                            text: context.tr(
                              'Dieselbe Frage steht schon in Zeile {0}.',
                              [row.duplicateOfRow],
                            ),
                          ),
                          null => const SizedBox.shrink(),
                        },
                      for (final note in row.notes)
                        _Notice(
                          icon: Icons.info_outline,
                          text: tableIssueText(context, note),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Cancel and import, attached to the bottom while the preview scrolls.
class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.count,
    required this.enabled,
    required this.onCancel,
    required this.onImport,
  });

  final int count;
  final bool enabled;
  final VoidCallback onCancel;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      shape: Border(top: BorderSide(color: scheme.outlineVariant)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: QuizmoSpace.lg,
            vertical: QuizmoSpace.sm,
          ),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: QuizmoSpace.md,
            runSpacing: QuizmoSpace.xs,
            children: [
              TextButton(
                key: const ValueKey('table-cancel'),
                onPressed: onCancel,
                child: Text(context.tr('Abbrechen')),
              ),
              FilledButton.icon(
                key: const ValueKey('table-import'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: enabled ? onImport : null,
                icon: const Icon(Icons.playlist_add_check),
                label: Text(context.tr('{0} Fragen importieren', [count])),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
