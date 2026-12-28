/// The ways a whole library leaves this device and comes in (#222, #224): to
/// an app in the LAN, into a file and out of one.
library;

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/data/export_names.dart';
import '../../core/handover/handover_session.dart';
import '../../core/library/library_document.dart';
import '../../core/library/library_files.dart';
import '../../core/library/library_media.dart';
import '../common/progress_dialog.dart';
import '../common/quizmo_theme.dart';
import '../common/save_file.dart';
import '../common/save_file_path.dart';
import '../handover/handover_send_dialog.dart';
import '../l10n/app_localizations.dart';
import 'library_sync_page.dart';
import 'library_sync_service.dart';

void _tell(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

/// What the person wants to do with the whole library.
enum LibraryAction { send, export, import }

/// Asks for a [LibraryAction]; `null` when closed.
Future<LibraryAction?> askLibraryAction(BuildContext context) =>
    showDialog<LibraryAction>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(context.tr('Ganze Bibliothek')),
        children: [
          for (final (action, icon, title, text) in [
            if (handoverSupported)
              (
                LibraryAction.send,
                Icons.sync,
                'Auf ein anderes Gerät bringen',
                'Direkt im WLAN, von App zu App. Schon vorhandene Bilder werden nicht noch einmal übertragen.',
              ),
            (
              LibraryAction.export,
              Icons.save_alt,
              'Als Datei exportieren',
              'Als Sicherung oder für ein Gerät im Browser.',
            ),
            (
              LibraryAction.import,
              Icons.file_open_outlined,
              'Aus einer Datei importieren',
              'Du siehst vorher, was sich ändert.',
            ),
          ])
            ListTile(
              key: ValueKey('library-action-${action.name}'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: QuizmoSpace.xl,
              ),
              leading: Icon(icon),
              title: Text(context.tr(title)),
              subtitle: Text(context.tr(text)),
              onTap: () => Navigator.of(context).pop(action),
            ),
        ],
      ),
    );

/// Offers the whole library to an app in the LAN (#222).
Future<void> sendLibraryToDevice(
  BuildContext context,
  LibrarySyncService service,
) async {
  late final LibraryDocument document;
  late final int items;
  await offerToDevice(
    context,
    kind: HandoverKind.library,
    title: () => context.tr('Bibliothek von „{0}“', [service.self.name]),
    items: () => items,
    mediaBytes: () => document.mediaBytes,
    file: (_) async {
      final contents = await service.load();
      items = contents.quizzes.length + contents.memes.sets.length;
      document = await service.document(contents);
      return document.encode();
    },
    media: (id) => libraryMediumOf(document, id),
  );
}

/// Exports the library, or what is chosen of it, as one file (#224).
Future<void> exportLibrary(
  BuildContext context,
  LibrarySyncService service,
) async {
  try {
    final contents = await runWithProgress(
      context,
      title: context.tr('Bibliothek wird exportiert'),
      work: (step) async {
        step('Bibliothek wird gelesen');
        return service.load();
      },
    );
    if (!context.mounted) return;
    final document = await showDialog<LibraryDocument>(
      context: context,
      builder: (_) =>
          _ExportDialog(contents: contents, document: service.document),
    );
    if (document == null || !context.mounted) return;
    final name = timestampedFileName(
      'quizmo-${service.self.name}',
      libraryFileExtension,
      fallback: 'quizmo',
    );
    final title = context.tr('Bibliothek exportieren');
    const mimeType = 'application/octet-stream';
    final bool saved;
    if (savesFromFiles) {
      final path = await newExportFilePath(name);
      try {
        if (!context.mounted) return;
        await runWithProgress(
          context,
          title: context.tr('Bibliothek wird exportiert'),
          work: (step) {
            step('Datei wird geschrieben');
            return writeLibraryTo(path, document);
          },
        );
        saved = await saveFileFromPath(
          name,
          path,
          mimeType: mimeType,
          dialogTitle: title,
        );
      } finally {
        await deleteExportFile(path);
      }
    } else {
      saved = await saveFile(
        name,
        libraryFileBytes(document),
        mimeType: mimeType,
        dialogTitle: title,
      );
    }
    if (saved && context.mounted) {
      _tell(context, context.tr('Bibliothek exportiert.'));
    }
  } on Object catch (error) {
    if (context.mounted) {
      _tell(
        context,
        context.tr('Export fehlgeschlagen: {0}', [context.tr('$error')]),
      );
    }
  }
}

/// A picked library file.
typedef PickedLibrary = ({String? path, Uint8List? bytes, int size});

Future<PickedLibrary?> _pickLibrary() async {
  // Any file: pickers of phones do not know the ending.
  final file = await FilePicker.pickFile(type: FileType.any);
  if (file == null) return null;
  final size = await file.length() ?? 0;
  if (!kIsWeb && file.path != null) {
    return (path: file.path, bytes: null, size: size);
  }
  // Asked before anything is read: a browser has no room for it.
  return (
    path: null,
    bytes: size > libraryBrowserLimit ? null : await file.readAsBytes(),
    size: size,
  );
}

/// Imports a library file after showing what it changes (#224). Returns
/// whether it was taken.
Future<bool> importLibrary(
  BuildContext context,
  LibrarySyncService service, {
  @visibleForTesting Future<PickedLibrary?> Function() pick = _pickLibrary,
}) async {
  try {
    final picked = await pick();
    if (picked == null || !context.mounted) return false;
    if (picked.path == null && picked.bytes == null) {
      _tell(
        context,
        context.tr(
          'Diese Datei ist mit {0} zu groß für den Browser. Nimm die Quizmo-App oder exportiere weniger, zum Beispiel ohne Meme-Sets.',
          [librarySize(context, picked.size)],
        ),
      );
      return false;
    }
    final opened = await runWithProgress(
      context,
      title: context.tr('Bibliothek wird geöffnet'),
      work: (step) async {
        step('Datei wird gelesen');
        return openLibrary(
          picked.path == null
              ? MemoryLibraryBytes(picked.bytes!)
              : openLibraryFile(picked.path!),
        );
      },
    );
    if (!context.mounted) return false;
    final taken = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => LibrarySyncPage(
          document: opened.document,
          service: service,
          read: opened.read,
        ),
      ),
    );
    if ((taken ?? false) && context.mounted) {
      _tell(context, context.tr('Bibliothek übernommen.'));
    }
    return taken ?? false;
  } on Object catch (error) {
    if (context.mounted) {
      _tell(
        context,
        context.tr('Import fehlgeschlagen: {0}', [context.tr('$error')]),
      );
    }
    return false;
  }
}

/// What goes into the file, how large it gets, and that it holds ratings and
/// statistics.
class _ExportDialog extends StatefulWidget {
  const _ExportDialog({required this.contents, required this.document});

  final LibraryContents contents;
  final Future<LibraryDocument> Function(LibraryContents contents) document;

  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<_ExportDialog> {
  late bool _quizzes = widget.contents.quizzes.isNotEmpty;
  late bool _pool = widget.contents.pool.entries.isNotEmpty;
  late final Set<String> _sets = {...widget.contents.memes.sets.keys};

  LibraryDocument? _document;
  String? _error;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_measure());
  }

  /// The document of what is chosen, for its size; only the latest counts.
  Future<void> _measure() async {
    final asked = ++_asked;
    setState(() {
      _document = null;
      _error = null;
    });
    try {
      final document = await widget.document(
        widget.contents.only(
          quizzes: _quizzes,
          setIds: {..._sets},
          pool: _pool,
        ),
      );
      if (mounted && asked == _asked) setState(() => _document = document);
    } on Object catch (error) {
      if (mounted && asked == _asked) setState(() => _error = '$error');
    }
  }

  void _choose(VoidCallback change) {
    setState(change);
    unawaited(_measure());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final contents = widget.contents;
    final sets = contents.memes.sortedSets;
    final document = _document;
    final tooLarge =
        kIsWeb && (document?.mediaBytes ?? 0) > libraryBrowserLimit;
    final nothing = !_quizzes && !_pool && _sets.isEmpty;
    return AlertDialog(
      title: Text(context.tr('Bibliothek exportieren')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CheckboxListTile(
                key: const ValueKey('library-export-quizzes'),
                contentPadding: EdgeInsets.zero,
                value: _quizzes,
                onChanged: contents.quizzes.isEmpty
                    ? null
                    : (value) => _choose(() => _quizzes = value!),
                title: Text(context.tr('Quizze')),
                subtitle: Text('${contents.quizzes.length}'),
              ),
              CheckboxListTile(
                key: const ValueKey('library-export-pool'),
                contentPadding: EdgeInsets.zero,
                value: _pool,
                onChanged: contents.pool.entries.isEmpty
                    ? null
                    : (value) => _choose(() => _pool = value!),
                title: Text(context.tr('Fragenpool mit Statistik')),
                subtitle: Text('${contents.pool.entries.length}'),
              ),
              if (sets.isNotEmpty) ...[
                CheckboxListTile(
                  key: const ValueKey('library-export-sets'),
                  contentPadding: EdgeInsets.zero,
                  tristate: true,
                  value: _sets.isEmpty
                      ? false
                      : _sets.length == sets.length
                      ? true
                      : null,
                  onChanged: (_) => _choose(() {
                    final all = _sets.length == sets.length;
                    _sets.clear();
                    if (!all) _sets.addAll(contents.memes.sets.keys);
                  }),
                  title: Text(context.tr('Meme-Sets')),
                  subtitle: Text(
                    context.tr('{0} von {1}', [_sets.length, sets.length]),
                  ),
                ),
                for (final set in sets)
                  CheckboxListTile(
                    key: ValueKey('library-export-set-${set.id}'),
                    contentPadding: const EdgeInsetsDirectional.only(
                      start: QuizmoSpace.xl,
                    ),
                    dense: true,
                    value: _sets.contains(set.id),
                    onChanged: (value) => _choose(
                      () => value! ? _sets.add(set.id) : _sets.remove(set.id),
                    ),
                    title: Text(set.name),
                    subtitle: Text(
                      context.tr('{0} Vorlagen', [set.imageIds.length]),
                    ),
                  ),
              ],
              const SizedBox(height: QuizmoSpace.md),
              Text(
                _error != null
                    ? context.tr(_error!)
                    : document == null
                    ? context.tr('Größe wird berechnet …')
                    : context.tr('Größe: {0}', [
                        librarySize(context, document.mediaBytes),
                      ]),
                key: const ValueKey('library-export-size'),
                style: theme.textTheme.titleSmall,
              ),
              if (tooLarge)
                Text(
                  context.tr(
                    'Das ist zu groß für den Browser (höchstens {0}). Wähle weniger Meme-Sets.',
                    [librarySize(context, libraryBrowserLimit)],
                  ),
                  key: const ValueKey('library-export-too-large'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              const SizedBox(height: QuizmoSpace.sm),
              Text(
                context.tr(
                  'Die Datei enthält auch die Lösungen, die Statistik der Fragen und die Bewertungen der Meme-Vorlagen. Denk daran, bevor du sie weitergibst.',
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('Abbrechen')),
        ),
        FilledButton(
          key: const ValueKey('library-export-go'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: document == null || tooLarge || nothing
              ? null
              : () => Navigator.of(context).pop(document),
          child: Text(context.tr('Exportieren')),
        ),
      ],
    );
  }
}
