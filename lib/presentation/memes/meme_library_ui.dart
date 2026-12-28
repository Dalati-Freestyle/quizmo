/// Meme sets in the library (#116): cards, the set page with its templates,
/// importing ZIPs or folders (align, merge, copy, skip; box conflicts; similar
/// pictures), the duplicate check and the ZIP export.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/data/background.dart';
import '../../core/data/export_names.dart';
import '../../core/data/media_store.dart';
import '../../core/data/meme_archive_file.dart';
import '../../core/data/meme_archive.dart';
import '../../core/data/meme_box_suggestions.dart';
import '../../core/data/meme_duplicate_scan.dart';
import '../../core/data/meme_import.dart';
import '../../core/engine/meme_duplicates.dart';
import '../../core/models/models.dart';
import '../common/adaptive_layout.dart';
import '../common/progress_dialog.dart';
import '../common/quizmo_theme.dart';
import '../common/save_file_path.dart';
import '../handover/handover_send_dialog.dart';
import '../l10n/app_localizations.dart';
import 'meme_box_editor.dart';
import 'meme_file_transfer.dart';
import 'meme_library_access.dart';
import 'meme_merge_dialog.dart';
import 'meme_view.dart' show MemeStill;
import 'meme_look.dart';

/// Saves quizzes that follow their sets or come with an archive.
typedef SaveQuizzes = Future<void> Function(List<Quiz> quizzes);

/// The theme stretches filled buttons to the full width; next to other
/// buttons (cards, dialogs, app bars) they keep their own.
final ButtonStyle _inRow = FilledButton.styleFrom(
  minimumSize: const Size(0, 44),
);

void _snack(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

/// A meme set in the library list.
class MemeSetCard extends StatelessWidget {
  /// Creates the card.
  const MemeSetCard({
    required this.set,
    required this.library,
    required this.quizzes,
    required this.saveQuizzes,
    super.key,
  });

  final MemeSet set;
  final MemeLibrary library;

  /// All quizzes of the library (to show and follow the users of the set).
  final List<Quiz> quizzes;
  final SaveQuizzes saveQuizzes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final images = library.imagesOf(set);
    final untagged = images.where((image) => !image.isTagged).length;
    final users = [
      for (final quiz in quizzes)
        if (quiz.format case MemeFormat(:final sets)
            when sets.any((ref) => ref.id == set.id))
          quiz.name,
    ];
    void open() => openMemeSet(context, set.id, quizzes, saveQuizzes);

    // The anatomy of the quiz cards around it: the name first, what it is
    // as quiet details, one marked action and the rest as icons.
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget detail(IconData icon, String text, {Color? color}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color ?? scheme.outline),
        const SizedBox(width: QuizmoSpace.xs),
        Flexible(
          child: Text(text, style: quiet, overflow: TextOverflow.ellipsis),
        ),
      ],
    );

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          set.name,
          style: theme.textTheme.titleLarge,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: QuizmoSpace.sm),
        Wrap(
          spacing: QuizmoSpace.lg,
          runSpacing: QuizmoSpace.xs,
          children: [
            detail(
              Icons.collections_outlined,
              context.tr('{0} Vorlagen', [images.length]),
            ),
            if (untagged > 0)
              detail(
                Icons.label_off_outlined,
                context.tr('{0} ohne Textfelder', [untagged]),
                color: QuizmoColors.of(context).warning,
              ),
          ],
        ),
        if (users.isNotEmpty) ...[
          const SizedBox(height: QuizmoSpace.md),
          Text(
            context.tr('Verwendet in: {0}', [users.join(', ')]),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.45,
            ),
          ),
        ],
        if (images.isNotEmpty) ...[
          const SizedBox(height: QuizmoSpace.md),
          SizedBox(
            height: _stripHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: images.length < 8 ? images.length : 8,
              separatorBuilder: (_, _) => const SizedBox(width: QuizmoSpace.xs),
              itemBuilder: (_, index) =>
                  _Thumb(image: images[index], height: _stripHeight),
            ),
          ),
        ],
      ],
    );

    final primary = FilledButton.tonalIcon(
      style: _inRow,
      onPressed: open,
      icon: const Icon(Icons.photo_library_outlined),
      label: Text(context.tr('Öffnen')),
    );
    final secondary = <Widget>[
      IconButton(
        tooltip: context.tr('Als ZIP exportieren'),
        onPressed: () => exportMemeSets(context, [set]),
        icon: const Icon(Icons.file_download_outlined),
      ),
      PopupMenuButton<String>(
        tooltip: context.tr('Aktionen für {0}', [set.name]),
        onSelected: (action) async {
          switch (action) {
            case 'open':
              await openMemeSet(context, set.id, quizzes, saveQuizzes);
            case 'rename':
              await _rename(context);
            case 'export':
              await exportMemeSets(context, [set]);
            case 'send':
              await sendMemeSetsToDevice(context, [set]);
            case 'check':
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => MemeLook(
                    child: MemeDuplicateCheckPage(
                      setId: set.id,
                      quizzes: quizzes,
                      saveQuizzes: saveQuizzes,
                    ),
                  ),
                ),
              );
            case 'merge':
              await mergeMemeSets(
                context,
                quizzes: quizzes,
                saveQuizzes: saveQuizzes,
                preselected: set.id,
              );
            case 'trash':
              await _trash(context, users);
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(value: 'open', child: Text(context.tr('Öffnen'))),
          PopupMenuItem(value: 'rename', child: Text(context.tr('Umbenennen'))),
          PopupMenuItem(
            value: 'export',
            child: Text(context.tr('Als ZIP exportieren')),
          ),
          if (handoverSupported)
            PopupMenuItem(
              value: 'send',
              child: Text(context.tr('An Gerät im WLAN senden')),
            ),
          PopupMenuItem(
            value: 'check',
            child: Text(context.tr('Nach Duplikaten durchsuchen')),
          ),
          if (library.sets.length > 1)
            PopupMenuItem(
              value: 'merge',
              child: Text(context.tr('Mit anderen Sets zusammenfassen')),
            ),
          // Deleting stands apart from the everyday entries.
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'trash',
            child: Row(
              children: [
                Icon(Icons.delete_outline, size: 20, color: scheme.error),
                const SizedBox(width: QuizmoSpace.sm),
                Text(
                  context.tr('Löschen'),
                  style: TextStyle(color: scheme.error),
                ),
              ],
            ),
          ),
        ],
      ),
    ];

    return Card(
      key: ValueKey('meme-set-${set.id}'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            QuizmoSpace.xl,
            QuizmoSpace.lg,
            QuizmoSpace.md,
            QuizmoSpace.lg,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) => constraints.maxWidth < 560
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: QuizmoSpace.md),
                        child: text,
                      ),
                      const SizedBox(height: QuizmoSpace.lg),
                      Row(
                        children: [
                          Expanded(child: primary),
                          const SizedBox(width: QuizmoSpace.xs),
                          ...secondary,
                        ],
                      ),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: text),
                      const SizedBox(width: QuizmoSpace.xl),
                      primary,
                      const SizedBox(width: QuizmoSpace.xs),
                      ...secondary,
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  /// Height of the strip of template pictures.
  static const double _stripHeight = 56;

  Future<void> _rename(BuildContext context) async {
    final name = await _askName(
      context,
      title: context.tr('Meme-Set umbenennen'),
      initial: set.name,
    );
    if (name == null) return;
    await MemeLibraryAccess.instance.update(
      (library) => library.renameSet(set.id, name),
    );
  }

  Future<void> _trash(BuildContext context, List<String> users) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('„{0}“ löschen?', [set.name])),
        // A column to read, not a line as wide as the window.
        content: SizedBox(
          width: 420,
          child: Text(
            users.isEmpty
                ? context.tr(
                    'Das Set kommt in den Papierkorb der Meme-Sets und lässt sich wiederherstellen.',
                  )
                : context.tr(
                    'Das Set wird noch verwendet von: {0}. Diese Quizze lassen sich ohne das Set nicht spielen. Das Set kommt in den Papierkorb und lässt sich wiederherstellen.',
                    [users.join(', ')],
                  ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.tr('Cancel')),
          ),
          FilledButton(
            style: _inRow.copyWith(
              backgroundColor: WidgetStatePropertyAll(
                Theme.of(context).colorScheme.error,
              ),
              foregroundColor: WidgetStatePropertyAll(
                Theme.of(context).colorScheme.onError,
              ),
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.tr('Löschen')),
          ),
        ],
      ),
    );
    if (ok ?? false) {
      await MemeLibraryAccess.instance.update(
        (library) => library.trashSet(set.id),
      );
    }
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.image, required this.height});

  final MemeImage image;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (!image.asset.hasData) {
      return SizedBox(width: height, height: height);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(QuizmoRadius.sm),
      child: SizedBox(
        height: height,
        width: height * (image.shownRatio(image.crop) ?? 1),
        child: MemeStill(
          image: image,
          fit: BoxFit.cover,
          cacheHeight: (height * 2).round(),
        ),
      ),
    );
  }
}

Future<String?> _askName(
  BuildContext context, {
  required String title,
  String initial = '',
}) async {
  final name = await showDialog<String>(
    context: context,
    builder: (context) => _NameDialog(title: title, initial: initial),
  );
  final trimmed = name?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.initial});
  final String title;
  final String initial;
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      key: const ValueKey('meme-name-field'),
      controller: controller,
      autofocus: true,
      decoration: InputDecoration(labelText: context.tr('Name')),
      onSubmitted: (value) => Navigator.of(context).pop(value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.tr('Cancel')),
      ),
      FilledButton(
        key: const ValueKey('meme-name-ok'),
        style: _inRow,
        onPressed: () => Navigator.of(context).pop(controller.text),
        child: Text(context.tr('OK')),
      ),
    ],
  );
}

/// Creates an empty set and opens it.
Future<void> createMemeSet(
  BuildContext context,
  List<Quiz> quizzes,
  SaveQuizzes saveQuizzes,
) async {
  final name = await _askName(context, title: context.tr('Neues Meme-Set'));
  if (name == null || !context.mounted) return;
  MemeSet? created;
  await MemeLibraryAccess.instance.update((library) {
    final (next, set) = library.createSet(name);
    created = set;
    return next;
  });
  if (created != null && context.mounted) {
    await openMemeSet(context, created!.id, quizzes, saveQuizzes);
  }
}

/// Opens the page of the set [setId].
Future<void> openMemeSet(
  BuildContext context,
  String setId,
  List<Quiz> quizzes,
  SaveQuizzes saveQuizzes,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => MemeLook(
      child: MemeSetPage(
        setId: setId,
        quizzes: quizzes,
        saveQuizzes: saveQuizzes,
      ),
    ),
  ),
);

/// Writes [sets] (and [quiz], a Meme-Party) as a ZIP.
Future<void> exportMemeSets(
  BuildContext context,
  List<MemeSet> sets, {
  Quiz? quiz,
}) async {
  try {
    final library = await MemeLibraryAccess.instance.load();
    final current = [for (final set in sets) library.sets[set.id] ?? set];
    final missing = [
      for (final set in current)
        if (!library.sets.containsKey(set.id)) set.name,
    ];
    if (missing.isNotEmpty) {
      if (context.mounted) {
        _snack(
          context,
          context.tr('Diese Meme-Sets fehlen auf diesem Gerät: {0}', [
            missing.join(', '),
          ]),
        );
      }
      return;
    }
    if (!context.mounted) return;
    final stem = quiz?.name ?? current.map((s) => s.name).join('-');
    final fileName = timestampedFileName(
      stem,
      memeArchiveExtension,
      fallback: 'memes',
    );
    final dialogTitle = context.tr('Meme-Sets als ZIP exportieren');
    final bool saved;
    if (savesFromFiles) {
      // Apps (#210): picture after picture into a file, in the background;
      // the archive is never in memory as a whole.
      final path = await newExportFilePath(fileName);
      try {
        if (!context.mounted) return;
        await runWithProgress(
          context,
          title: context.tr('Meme-Sets werden exportiert'),
          work: (step) async {
            step('Datei wird geschrieben');
            await computeInBackground(_writeArchive, (
              path: path,
              library: _onlyImagesOf(library, current),
              sets: current,
              quiz: quiz,
            ));
          },
        );
        saved = await saveFileFromPath(
          fileName,
          path,
          mimeType: 'application/zip',
          dialogTitle: dialogTitle,
        );
      } finally {
        await deleteExportFile(path);
      }
    } else {
      saved = await saveMemeZip(
        fileName,
        encodeMemeArchive(library, current, quiz: quiz),
        dialogTitle: dialogTitle,
      );
    }
    if (saved && context.mounted) {
      _snack(context, context.tr('Meme-Sets exportiert.'));
    }
  } on Object catch (error) {
    if (context.mounted) {
      _snack(context, context.tr('Export fehlgeschlagen: {0}', ['$error']));
    }
  }
}

// Top level jobs for the background: they take nothing along but their
// arguments (#159).
void _writeArchive(
  ({String path, MemeLibrary library, List<MemeSet> sets, Quiz? quiz}) job,
) => encodeMemeArchiveFile(job.path, job.library, job.sets, quiz: job.quiz);

/// Only the templates of [sets] go into the background isolate.
MemeLibrary _onlyImagesOf(MemeLibrary library, List<MemeSet> sets) =>
    MemeLibrary(
      images: {
        for (final set in sets)
          for (final image in library.imagesOf(set)) image.id: image,
      },
    );

MemeArchive _setsFromFolder(
  ({Map<String, Uint8List> files, String name}) job,
) => memeSetsFromFiles(job.files, fallbackName: job.name);

MemeArchive _archiveFromZip(
  ({String? path, Uint8List? bytes, String name, MediaStaging? staging}) job,
) => switch (job.path) {
  final path? => decodeMemeArchiveFile(
    path,
    fallbackName: job.name,
    staging: job.staging,
  ),
  null => decodeMemeArchive(job.bytes!, fallbackName: job.name),
};

/// Imports a ZIP or (apps) a folder of meme sets; the Meme-Party of an
/// archive is saved through [saveQuizzes] (`null`: only the sets, e.g. on a
/// player's device).
Future<void> importMemeFiles(
  BuildContext context, {
  required List<Quiz> quizzes,
  SaveQuizzes? saveQuizzes,
  bool folder = false,
}) async {
  try {
    final MemeArchive archive;
    if (folder) {
      final picked = await pickMemeFolder(
        dialogTitle: context.tr('Ordner mit Meme-Sets wählen'),
      );
      if (picked == null || !context.mounted) return;
      archive = await runWithProgress(
        context,
        title: context.tr('Meme-Sets werden importiert'),
        work: (step) async {
          step('Bilder werden gelesen');
          return computeInBackground(_setsFromFolder, (
            files: picked.files,
            name: picked.name,
          ));
        },
      );
    } else {
      final picked = await pickMemeZip(
        dialogTitle: context.tr('Meme-Sets importieren (ZIP)'),
      );
      if (picked == null || !context.mounted) return;
      await importMemeZip(
        context,
        picked,
        quizzes: quizzes,
        saveQuizzes: saveQuizzes,
      );
      return;
    }
    if (!context.mounted) return;
    if (archive.sets.isEmpty) {
      _snack(context, context.tr('Keine Meme-Bilder gefunden.'));
      return;
    }
    await importMemeArchive(
      context,
      archive,
      quizzes: quizzes,
      saveQuizzes: saveQuizzes,
    );
  } on MemeArchiveUpdateRequiredException {
    if (context.mounted) {
      _snack(
        context,
        context.tr(
          'Diese Datei braucht eine neuere Quizmo-Version. Bitte Quizmo aktualisieren und erneut importieren.',
        ),
      );
    }
  } on Object catch (error) {
    if (context.mounted) {
      _snack(
        context,
        context.tr('Import fehlgeschlagen: {0}', [
          error is MemeArchiveException ? context.tr(error.message) : '$error',
        ]),
      );
    }
  }
}

/// Imports the archive [picked] (chosen, or handed over by another device,
/// #176). Returns whether something was taken; problems are told here.
Future<bool> importMemeZip(
  BuildContext context,
  PickedMemeZip picked, {
  required List<Quiz> quizzes,
  SaveQuizzes? saveQuizzes,
}) async {
  MediaStaging? staging;
  try {
    staging = picked.path == null
        ? null
        : await MemeLibraryAccess.instance.createStaging();
    if (!context.mounted) return false;
    final fallback = picked.name.replaceAll(
      RegExp(r'(\.quizmo-memes)?\.zip$', caseSensitive: false),
      '',
    );
    // Unpacking a large archive takes a while: away from the UI, with a
    // bar that shows it runs (#125).
    final archive = await runWithProgress(
      context,
      title: context.tr('Meme-Sets werden importiert'),
      work: (step) async {
        step('Archiv wird gelesen');
        // In the apps the archive is read inside the background isolate,
        // entry by entry from the disk: it is never held as a whole and
        // never copied between isolates (#125).
        return computeInBackground(_archiveFromZip, (
          path: picked.path,
          bytes: picked.bytes,
          name: fallback,
          staging: staging,
        ));
      },
    );
    if (!context.mounted) return false;
    if (archive.sets.isEmpty) {
      _snack(context, context.tr('Keine Meme-Bilder gefunden.'));
      return false;
    }
    return await importMemeArchive(
      context,
      archive,
      quizzes: quizzes,
      saveQuizzes: saveQuizzes,
    );
  } on MemeArchiveUpdateRequiredException {
    if (context.mounted) {
      _snack(
        context,
        context.tr(
          'Diese Datei braucht eine neuere Quizmo-Version. Bitte Quizmo aktualisieren und erneut importieren.',
        ),
      );
    }
    return false;
  } on Object catch (error) {
    if (context.mounted) {
      _snack(
        context,
        context.tr('Import fehlgeschlagen: {0}', [
          error is MemeArchiveException ? context.tr(error.message) : '$error',
        ]),
      );
    }
    return false;
  } finally {
    // What the save took over has moved into the store.
    await staging?.dispose();
  }
}

/// Lets the user decide how [archive] joins the library, then imports it.
Future<bool> importMemeArchive(
  BuildContext context,
  MemeArchive archive, {
  required List<Quiz> quizzes,
  SaveQuizzes? saveQuizzes,
}) async {
  final access = MemeLibraryAccess.instance;
  final library = await access.load();
  final plans = planMemeImport(library, archive);
  if (!context.mounted) return false;
  final decision = await showDialog<_ImportDecision>(
    context: context,
    builder: (_) => _MemeImportDialog(plans: plans, archive: archive),
  );
  if (decision == null || !context.mounted) return false;
  // Merging: similar pictures are only imported when chosen.
  final decisions = {...decision.sets};
  for (final plan in plans) {
    final chosen = decisions[plan.incoming.set.id];
    if (chosen?.mode != MemeSetImportMode.merge) continue;
    final similar = await _similarNewPictures(library, plan);
    if (!context.mounted) return false;
    if (similar.isEmpty) continue;
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _MergeSimilarDialog(similar: similar, library: library),
    );
    if (selected == null || !context.mounted) return false;
    decisions[plan.incoming.set.id] = MemeSetDecision(
      mode: MemeSetImportMode.merge,
      excludedImageIds: {
        for (final (image, _) in similar)
          if (!selected.contains(image.id)) image.id,
      },
    );
  }
  final next = await runWithProgress(
    context,
    title: context.tr('Meme-Sets werden importiert'),
    work: (step) {
      step('Bilder werden übernommen');
      return access.update(
        (library) => applyMemeImport(
          library,
          plans,
          decisions: decisions,
          boxChoices: decision.boxes,
        ),
        quizzes: quizzes,
        followQuizzes: saveQuizzes,
      );
    },
  );
  if (archive.quiz case final quiz? when saveQuizzes != null) {
    await saveQuizzes([withCurrentSetVersions(quiz, next)]);
  }
  if (context.mounted) {
    _snack(
      context,
      archive.skipped.isEmpty
          ? context.tr('Meme-Sets importiert.')
          : context.tr(
              'Meme-Sets importiert. Nicht unterstützt (nur PNG, JPEG, WebP, GIF, MP4): {0}',
              [archive.skipped.take(5).join(', ')],
            ),
    );
  }
  return true;
}

/// New pictures of [plan] that look like pictures already in the local set,
/// each with its most similar local picture. Decoding the pictures is slow,
/// so it runs in the background.
Future<List<(MemeImage, MemeImage)>> _similarNewPictures(
  MemeLibrary library,
  MemeSetImportPlan plan, {
  int maxDistance = kDefaultMemeSimilarity,
}) async {
  final existing = plan.existing;
  if (existing == null) return const [];
  final local = library.imagesOf(existing);
  final incoming = [
    for (final image in plan.incoming.images)
      if (plan.newImageIds.contains(image.id)) image,
  ];
  if (incoming.isEmpty || local.isEmpty) return const [];
  return computeInBackground(_closestLocalPictures, (
    local: local,
    incoming: incoming,
    maxDistance: maxDistance,
  ));
}

List<(MemeImage, MemeImage)> _closestLocalPictures(
  ({List<MemeImage> local, List<MemeImage> incoming, int maxDistance}) job,
) {
  final (:local, :incoming, :maxDistance) = job;
  final infos = memePictureInfos(local);
  final result = <(MemeImage, MemeImage)>[];
  for (final image in incoming) {
    final still = image.stillBytes;
    final info = still == null ? null : memePictureInfo(still);
    if (info == null) continue;
    MemeImage? best;
    var bestDistance = 65;
    for (final other in local) {
      final known = infos[other.id];
      if (known == null) continue;
      final distance = hashDistance(info.hash, known.hash);
      if (distance <= maxDistance && distance < bestDistance) {
        best = other;
        bestDistance = distance;
      }
    }
    if (best != null) result.add((image, best));
  }
  return result;
}

/// Default sensitivity of the duplicate check (differing hash bits).
const kDefaultMemeSimilarity = 8;

final class _ImportDecision {
  const _ImportDecision(this.sets, this.boxes);
  final Map<String, MemeSetDecision> sets;
  final Map<String, MemeBoxChoice> boxes;
}

class _MemeImportDialog extends StatefulWidget {
  const _MemeImportDialog({required this.plans, required this.archive});
  final List<MemeSetImportPlan> plans;
  final MemeArchive archive;
  @override
  State<_MemeImportDialog> createState() => _MemeImportDialogState();
}

class _MemeImportDialogState extends State<_MemeImportDialog> {
  late final modes = {
    for (final plan in widget.plans)
      plan.incoming.set.id: MemeSetImportMode.align,
  };
  final boxes = <String, MemeBoxChoice>{};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = widget.archive.quiz == null ? 0 : -1;
    return AlertDialog(
      title: Text(context.tr('Meme-Sets importieren')),
      content: SizedBox(
        width: 640,
        child: ListView(
          shrinkWrap: true,
          children: [
            if (widget.archive.quiz case final quiz?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.mood),
                title: Text(context.tr('Meme-Party „{0}“', [quiz.name])),
                subtitle: Text(
                  context.tr(
                    'Wird in die Bibliothek übernommen; ein vorhandenes Quiz mit derselben ID bekommt eine neue Version.',
                  ),
                ),
              ),
            for (final (index, plan) in widget.plans.indexed) ...[
              if (index > first) const Divider(height: QuizmoSpace.xl),
              _PlanTile(
                plan: plan,
                mode: modes[plan.incoming.set.id]!,
                onMode: (mode) =>
                    setState(() => modes[plan.incoming.set.id] = mode),
              ),
              if (plan.boxConflicts.isNotEmpty &&
                  modes[plan.incoming.set.id] != MemeSetImportMode.skip) ...[
                const SizedBox(height: QuizmoSpace.lg),
                Text(
                  context.tr(
                    '{0} Bilder haben hier andere Textfelder. Welche gelten?',
                    [plan.boxConflicts.length],
                  ),
                  style: theme.textTheme.titleSmall,
                ),
                // Under the question, not beside it: on a phone there is no
                // room for the text and two buttons in one line.
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Wrap(
                    spacing: QuizmoSpace.xs,
                    children: [
                      TextButton(
                        onPressed: () => setState(() {
                          for (final c in plan.boxConflicts) {
                            boxes[c.imageId] = MemeBoxChoice.local;
                          }
                        }),
                        child: Text(context.tr('Alle lokalen')),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          for (final c in plan.boxConflicts) {
                            boxes[c.imageId] = MemeBoxChoice.imported;
                          }
                        }),
                        child: Text(context.tr('Alle importierten')),
                      ),
                    ],
                  ),
                ),
                for (final conflict in plan.boxConflicts)
                  _BoxConflictRow(
                    conflict: conflict,
                    choice: boxes[conflict.imageId] ?? MemeBoxChoice.local,
                    onChoice: (choice) =>
                        setState(() => boxes[conflict.imageId] = choice),
                  ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('Cancel')),
        ),
        FilledButton(
          key: const ValueKey('meme-import-confirm'),
          style: _inRow,
          onPressed: () => Navigator.of(context).pop(
            _ImportDecision({
              for (final entry in modes.entries)
                entry.key: MemeSetDecision(mode: entry.value),
            }, boxes),
          ),
          child: Text(context.tr('Importieren')),
        ),
      ],
    );
  }
}

class _PlanTile extends StatelessWidget {
  const _PlanTile({
    required this.plan,
    required this.mode,
    required this.onMode,
  });

  final MemeSetImportPlan plan;
  final MemeSetImportMode mode;
  final ValueChanged<MemeSetImportMode> onMode;

  static const _options = [
    (
      MemeSetImportMode.align,
      'Angleichen',
      'Danach genau die Bilder der Datei; lokal überzählige verlassen das Set.',
    ),
    (
      MemeSetImportMode.merge,
      'Mergen',
      'Lokale Bilder bleiben, neue kommen dazu (ähnliche nur nach Auswahl).',
    ),
    (MemeSetImportMode.copy, 'Als Kopie', 'Als eigenes neues Set importieren.'),
    (MemeSetImportMode.skip, 'Überspringen', 'Nicht importieren.'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final set = plan.incoming.set;
    final summary = plan.isNew
        ? context.tr('Neues Set mit {0} Bildern.', [set.imageIds.length])
        : plan.unchanged
        ? context.tr('Schon vorhanden, unverändert.')
        : context.tr('Bekanntes Set: {0} neue Bilder, {1} lokal überzählige.', [
            plan.newImageIds.length,
            plan.surplusImageIds.length,
          ]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.collections_outlined),
          title: Text(set.name, style: theme.textTheme.titleMedium),
          subtitle: Text(summary),
        ),
        if (!plan.isNew && !plan.unchanged) ...[
          Wrap(
            spacing: QuizmoSpace.sm,
            runSpacing: QuizmoSpace.xs,
            children: [
              for (final (value, label, help) in _options)
                Tooltip(
                  message: context.tr(help),
                  child: ChoiceChip(
                    key: ValueKey('meme-import-${set.id}-${value.name}'),
                    label: Text(context.tr(label)),
                    selected: mode == value,
                    onSelected: (_) => onMode(value),
                  ),
                ),
            ],
          ),
          // What the chosen way does, readable without a pointer to hover.
          Padding(
            padding: const EdgeInsets.only(top: QuizmoSpace.sm),
            child: Text(
              context.tr(_options.firstWhere((option) => option.$1 == mode).$3),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _BoxConflictRow extends StatelessWidget {
  const _BoxConflictRow({
    required this.conflict,
    required this.choice,
    required this.onChoice,
  });

  final MemeBoxConflict conflict;
  final MemeBoxChoice choice;
  final ValueChanged<MemeBoxChoice> onChoice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = BorderRadius.circular(QuizmoRadius.sm);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (value, image, label) in [
            (MemeBoxChoice.local, conflict.local, 'Lokal'),
            (MemeBoxChoice.imported, conflict.imported, 'Importiert'),
          ])
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(QuizmoSpace.xs),
                child: Material(
                  color: choice == value
                      ? scheme.surfaceContainerHighest
                      : scheme.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: radius,
                    side: BorderSide(
                      width: 2,
                      color: choice == value
                          ? scheme.primary
                          : scheme.outlineVariant,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => onChoice(value),
                    child: Padding(
                      padding: const EdgeInsets.all(QuizmoSpace.sm),
                      child: Column(
                        children: [
                          MemeBoxPreview(image: image),
                          const SizedBox(height: QuizmoSpace.sm),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                choice == value
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_unchecked,
                                size: 18,
                                color: choice == value
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: QuizmoSpace.xs),
                              Flexible(
                                child: Text(
                                  context.tr('{0}: {1} Felder', [
                                    context.tr(label),
                                    image.boxes.length,
                                  ]),
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A small picture with its boxes outlined. Boxes nobody drew (the standard
/// top and bottom text of an untagged picture) are fainter.
class MemeBoxPreview extends StatelessWidget {
  /// Draws the outlines of [image]'s boxes on a still of it.
  const MemeBoxPreview({required this.image, super.key});
  final MemeImage image;
  @override
  Widget build(BuildContext context) {
    final colors = QuizmoColors.of(context);
    final strength = image.isTagged ? 1.0 : 0.55;
    return AspectRatio(
      aspectRatio: image.shownRatio(image.crop) ?? 4 / 3,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          return Stack(
            fit: StackFit.expand,
            children: [
              MemeStill(image: image),
              for (final box in image.effectiveBoxes)
                Positioned.fromRect(
                  rect: Rect.fromLTRB(
                    box.left * size.width,
                    box.top * size.height,
                    box.right * size.width,
                    box.bottom * size.height,
                  ),
                  // Gold with a dark hairline: readable on bright and on
                  // dark parts of any picture.
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: colors.onMarquee.withValues(
                          alpha: 0.6 * strength,
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(1),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: colors.marquee.withValues(alpha: strength),
                            width: 2,
                          ),
                        ),
                      ),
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

class _MergeSimilarDialog extends StatefulWidget {
  const _MergeSimilarDialog({required this.similar, required this.library});
  final List<(MemeImage, MemeImage)> similar;
  final MemeLibrary library;
  @override
  State<_MergeSimilarDialog> createState() => _MergeSimilarDialogState();
}

class _MergeSimilarDialogState extends State<_MergeSimilarDialog> {
  /// Similar pictures are not imported unless selected.
  final selected = <String>{};

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('Ähnliche Bilder')),
    content: SizedBox(
      width: 640,
      child: ListView(
        shrinkWrap: true,
        children: [
          Text(
            context.tr(
              'Diese neuen Bilder sehen Bildern aus dem Set ähnlich. Nur ausgewählte werden importiert.',
            ),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          for (final (image, local) in widget.similar)
            CheckboxListTile(
              key: ValueKey('meme-similar-${image.id}'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: selected.contains(image.id),
              onChanged: (value) => setState(
                () =>
                    value! ? selected.add(image.id) : selected.remove(image.id),
              ),
              title: Row(
                children: [
                  _Thumb(image: image, height: 64),
                  const SizedBox(width: QuizmoSpace.sm),
                  const Icon(Icons.compare_arrows),
                  const SizedBox(width: QuizmoSpace.sm),
                  _Thumb(image: local, height: 64),
                ],
              ),
              subtitle: Text(
                context.tr('Neu: {0} · Im Set: {1}', [image.name, local.name]),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        key: const ValueKey('meme-similar-none'),
        onPressed: () => Navigator.of(context).pop(<String>{}),
        child: Text(context.tr('Keines importieren')),
      ),
      TextButton(
        key: const ValueKey('meme-similar-all'),
        onPressed: () => setState(
          () => selected.addAll([
            for (final (image, _) in widget.similar) image.id,
          ]),
        ),
        child: Text(context.tr('Alle auswählen')),
      ),
      FilledButton(
        key: const ValueKey('meme-similar-confirm'),
        style: _inRow,
        onPressed: () => Navigator.of(context).pop({...selected}),
        child: Text(context.tr('Mergen')),
      ),
    ],
  );
}

/// The templates of one set: add pictures, edit text boxes, remove.
class MemeSetPage extends StatefulWidget {
  /// Opens the set [setId].
  const MemeSetPage({
    required this.setId,
    required this.quizzes,
    required this.saveQuizzes,
    super.key,
  });

  final String setId;
  final List<Quiz> quizzes;
  final SaveQuizzes saveQuizzes;

  @override
  State<MemeSetPage> createState() => _MemeSetPageState();
}

class _MemeSetPageState extends State<MemeSetPage> {
  bool onlyUntagged = false;
  final selected = <String>{};

  /// Search in the names of the templates ("Ariel" shows the Ariel memes).
  final search = TextEditingController();
  String query = '';

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  MemeLibraryAccess get access => MemeLibraryAccess.instance;

  Future<MemeLibrary> _update(MemeLibrary Function(MemeLibrary) change) =>
      access.update(
        change,
        quizzes: widget.quizzes,
        followQuizzes: widget.saveQuizzes,
      );

  Future<void> _addPictures() async {
    final files = await pickMemePictures(
      dialogTitle: context.tr('Bilder hinzufügen'),
    );
    if (files.isEmpty) return;
    final archive = memeSetsFromFiles({
      for (final file in files) file.name: file.bytes,
    }, fallbackName: 'x');
    final images = [for (final set in archive.sets) ...set.images];
    await _update((library) => library.addToSet(widget.setId, images));
    if (mounted && archive.skipped.isNotEmpty) {
      _snack(
        context,
        context.tr('Nicht unterstützt (nur PNG, JPEG, WebP, GIF, MP4): {0}', [
          archive.skipped.join(', '),
        ]),
      );
    }
  }

  /// Applies the text boxes an AI suggested (`docs/ai-meme-guide.md`).
  Future<void> _applyAiBoxes() async {
    try {
      final contents = await pickMemeBoxFile(
        dialogTitle: context.tr('KI-Textfelder übernehmen'),
      );
      if (contents == null || !mounted) return;
      final boxes = parseMemeBoxFile(contents);
      final library = await access.load();
      final set = library.sets[widget.setId];
      if (set == null || !mounted) return;
      final matching = [
        for (final image in library.imagesOf(set))
          if (boxes.containsKey(image.name.toLowerCase())) image,
      ];
      final tagged = matching.where((image) => image.isTagged).length;
      var overwrite = false;
      if (tagged > 0) {
        final choice = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(context.tr('KI-Textfelder übernehmen')),
            content: SizedBox(
              width: 420,
              child: Text(
                context.tr(
                  '{0} Bilder passen, {1} davon haben schon Textfelder. Sollen diese überschrieben werden?',
                  [matching.length, tagged],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(context.tr('Cancel')),
              ),
              TextButton(
                key: const ValueKey('meme-ai-only-missing'),
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(context.tr('Nur Bilder ohne Textfelder')),
              ),
              FilledButton(
                key: const ValueKey('meme-ai-overwrite'),
                style: _inRow,
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(context.tr('Alle überschreiben')),
              ),
            ],
          ),
        );
        if (choice == null || !mounted) return;
        overwrite = choice;
      }
      var applied = 0;
      var unmatched = const <String>[];
      await access.update((library) {
        final result = applyMemeBoxSuggestions(
          library,
          widget.setId,
          boxes,
          overwrite: overwrite,
        );
        applied = result.applied;
        unmatched = result.unmatched;
        return result.library;
      });
      if (!mounted) return;
      _snack(
        context,
        unmatched.isEmpty
            ? context.tr('Textfelder für {0} Bilder übernommen.', [applied])
            : context.tr(
                'Textfelder für {0} Bilder übernommen. Ohne passendes Bild: {1}',
                [applied, unmatched.take(5).join(', ')],
              ),
      );
    } on MemeBoxFileException catch (error) {
      if (mounted) _snack(context, context.tr(error.message));
    }
  }

  Future<void> _edit(MemeImage image) async {
    final edited = await Navigator.of(context).push<MemeImage>(
      MaterialPageRoute(
        builder: (_) => MemeLook(child: MemeBoxEditorPage(image: image)),
      ),
    );
    if (edited == null) return;
    // The boxes belong to the picture: no new set version.
    await access.update((library) => library.withImage(edited));
  }

  Future<void> _removeSelected() async {
    final ids = {...selected};
    setState(selected.clear);
    await _update((library) => library.removeFromSet(widget.setId, ids));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<MemeLibrary?>(
    valueListenable: access.library,
    builder: (context, library, _) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final set = library?.sets[widget.setId];
      if (library == null || set == null) {
        return Scaffold(
          appBar: AppBar(),
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(QuizmoSpace.xl),
              child: Text(
                context.tr('Das Meme-Set gibt es nicht mehr.'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        );
      }
      final all = library.imagesOf(set);
      final images = [
        for (final image in all)
          if ((!onlyUntagged || !image.isTagged) &&
              memeNameMatches(image.name, query))
            image,
      ];
      // On a phone the bar has room for the name and icons only.
      final compact = !formFactorOf(context).isWide;
      return Scaffold(
        appBar: AppBar(
          title: Text(set.name),
          actions: [
            if (selected.isNotEmpty)
              compact
                  ? IconButton(
                      key: const ValueKey('meme-set-remove-selected'),
                      tooltip: context.tr('{0} entfernen', [selected.length]),
                      onPressed: _removeSelected,
                      icon: Badge(
                        backgroundColor: scheme.error,
                        textColor: scheme.onError,
                        label: Text('${selected.length}'),
                        child: const Icon(Icons.delete_outline),
                      ),
                    )
                  : TextButton.icon(
                      key: const ValueKey('meme-set-remove-selected'),
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.error,
                      ),
                      onPressed: _removeSelected,
                      icon: const Icon(Icons.delete_outline),
                      label: Text(
                        context.tr('{0} entfernen', [selected.length]),
                      ),
                    ),
            IconButton(
              key: const ValueKey('meme-set-ai-boxes'),
              tooltip: context.tr('KI-Textfelder übernehmen'),
              onPressed: _applyAiBoxes,
              icon: const Icon(Icons.auto_awesome_outlined),
            ),
            IconButton(
              tooltip: context.tr('Als ZIP exportieren'),
              onPressed: () => exportMemeSets(context, [set]),
              icon: const Icon(Icons.file_download_outlined),
            ),
            // Bringing pictures in is the marked action, at the end.
            if (compact)
              IconButton(
                key: const ValueKey('meme-set-add-pictures'),
                tooltip: context.tr('Bilder hinzufügen'),
                onPressed: _addPictures,
                icon: const Icon(Icons.add_photo_alternate_outlined),
              )
            else ...[
              const SizedBox(width: QuizmoSpace.xs),
              FilledButton.tonalIcon(
                key: const ValueKey('meme-set-add-pictures'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: _addPictures,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text(context.tr('Bilder hinzufügen')),
              ),
            ],
            const SizedBox(width: QuizmoSpace.sm),
          ],
        ),
        // Only the rows on screen are built (a set may hold thousands of
        // templates; building all of them ran a phone out of memory).
        body: LayoutBuilder(
          builder: (context, constraints) {
            const gap = QuizmoSpace.md;
            final inner = constraints.maxWidth - 2 * QuizmoSpace.lg;
            // Tiles of one width that fill the line: two on a phone.
            final columns = ((inner + gap) / (200 + gap)).floor().clamp(2, 12);
            final width = ((inner - gap * (columns - 1)) / columns)
                .floorToDouble();
            final rows = all.isEmpty ? 0 : (images.length / columns).ceil();
            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    QuizmoSpace.lg,
                    QuizmoSpace.lg,
                    QuizmoSpace.lg,
                    0,
                  ),
                  sliver: SliverList.list(
                    children: [
                      if (all.isEmpty)
                        _EmptySet(onAdd: _addPictures)
                      else ...[
                        TextField(
                          key: const ValueKey('meme-set-search'),
                          controller: search,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search),
                            hintText: context.tr('Vorlagen durchsuchen'),
                            suffixIcon: query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: context.tr('Suche löschen'),
                                    icon: const Icon(Icons.close),
                                    onPressed: () {
                                      search.clear();
                                      setState(() => query = '');
                                    },
                                  ),
                          ),
                          onChanged: (value) => setState(() => query = value),
                        ),
                        const SizedBox(height: QuizmoSpace.md),
                        Row(
                          children: [
                            FilterChip(
                              key: const ValueKey('meme-filter-untagged'),
                              label: Text(context.tr('Ohne Textfelder')),
                              selected: onlyUntagged,
                              onSelected: (value) =>
                                  setState(() => onlyUntagged = value),
                            ),
                            const SizedBox(width: QuizmoSpace.md),
                            Expanded(
                              child: Text(
                                images.length == all.length
                                    ? context.tr('{0} Vorlagen', [
                                        images.length,
                                      ])
                                    : context.tr('{0} von {1} Vorlagen', [
                                        images.length,
                                        all.length,
                                      ]),
                                textAlign: TextAlign.end,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: QuizmoSpace.lg),
                        if (images.isEmpty)
                          query.trim().isNotEmpty
                              ? EmptyHint(
                                  context.tr('Keine Vorlage passt zu „{0}“.', [
                                    query.trim(),
                                  ]),
                                  icon: Icons.search_off,
                                )
                              : EmptyHint(
                                  context.tr('Alle Vorlagen haben Textfelder.'),
                                  icon: Icons.label_outline,
                                ),
                      ],
                    ],
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    QuizmoSpace.lg,
                    0,
                    QuizmoSpace.lg,
                    QuizmoSpace.xxl,
                  ),
                  sliver: SliverList.builder(
                    itemCount: rows,
                    itemBuilder: (context, row) => Padding(
                      padding: EdgeInsets.only(
                        bottom: row < rows - 1 ? gap : 0,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var column = 0; column < columns; column++) ...[
                            if (column > 0) const SizedBox(width: gap),
                            SizedBox(
                              width: width,
                              child: row * columns + column < images.length
                                  ? _tile(images[row * columns + column])
                                  : null,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );
    },
  );

  Widget _tile(MemeImage image) => _TemplateTile(
    key: ValueKey('meme-template-tile-${image.id}'),
    image: image,
    selected: selected.contains(image.id),
    onEdit: () => _edit(image),
    onSelect: (value) => setState(
      () => value ? selected.add(image.id) : selected.remove(image.id),
    ),
  );
}

/// A set without pictures: says what to do and offers it.
class _EmptySet extends StatelessWidget {
  const _EmptySet({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.xxl),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(QuizmoRadius.lg),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(QuizmoSpace.lg),
                  child: Icon(
                    Icons.collections_outlined,
                    size: 32,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(height: QuizmoSpace.xl),
              Text(
                context.tr('Noch keine Vorlagen. Füge Bilder hinzu.'),
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: QuizmoSpace.xl),
              FilledButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text(context.tr('Bilder hinzufügen')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One template of a set: the picture with its boxes on an even ground,
/// below it the name and whether it has text boxes (as words, not only as
/// an icon).
class _TemplateTile extends StatelessWidget {
  const _TemplateTile({
    required this.image,
    super.key,
    required this.selected,
    required this.onEdit,
    required this.onSelect,
  });

  final MemeImage image;
  final bool selected;
  final VoidCallback onEdit;
  final ValueChanged<bool> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = image.isTagged
        ? context.tr('{0} Textfelder', [image.boxes.length])
        : context.tr('Ohne Textfelder');
    return Card(
      key: ValueKey('meme-template-${image.id}'),
      clipBehavior: Clip.antiAlias,
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(QuizmoRadius.md),
              side: BorderSide(color: scheme.primary, width: 2),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              // Every tile the same height, whatever the picture's shape.
              AspectRatio(
                aspectRatio: 4 / 3,
                child: ColoredBox(
                  color: scheme.surfaceContainerHighest,
                  child: InkWell(
                    onTap: onEdit,
                    child: Center(child: MemeBoxPreview(image: image)),
                  ),
                ),
              ),
              Positioned(
                left: QuizmoSpace.sm,
                top: QuizmoSpace.sm,
                // On its own ground, so the box shows on any picture.
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surface.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(QuizmoRadius.sm),
                  ),
                  child: SizedBox.square(
                    dimension: 40,
                    child: Checkbox(
                      value: selected,
                      onChanged: (value) => onSelect(value ?? false),
                      semanticLabel: context.tr('{0} auswählen', [image.name]),
                    ),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              QuizmoSpace.sm,
              QuizmoSpace.sm,
              QuizmoSpace.xs,
              QuizmoSpace.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        image.name.isEmpty ? context.tr('Vorlage') : image.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 2),
                      Tooltip(
                        message: image.isTagged
                            ? status
                            : context.tr('Ohne Textfelder (oben/unten)'),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              image.isTagged
                                  ? Icons.label_outline
                                  : Icons.label_off_outlined,
                              size: 16,
                              color: image.isTagged
                                  ? scheme.outline
                                  : QuizmoColors.of(context).warning,
                            ),
                            const SizedBox(width: QuizmoSpace.xs),
                            Flexible(
                              child: Text(
                                status,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: context.tr('Textfelder bearbeiten'),
                  // Leaves the words beside it their room in a narrow tile.
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: onEdit,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The duplicate check of one set or (setId `null`) of every picture.
class MemeDuplicateCheckPage extends StatefulWidget {
  /// Opens the check.
  const MemeDuplicateCheckPage({
    required this.quizzes,
    required this.saveQuizzes,
    this.setId,
    super.key,
  });

  final String? setId;
  final List<Quiz> quizzes;
  final SaveQuizzes saveQuizzes;

  @override
  State<MemeDuplicateCheckPage> createState() => _MemeDuplicateCheckPageState();
}

class _MemeDuplicateCheckPageState extends State<MemeDuplicateCheckPage> {
  int sensitivity = kDefaultMemeSimilarity;
  Map<String, MemePictureInfo>? infos;
  List<MemeImage> images = const [];

  /// Pictures read so far while scanning (progress), of [scanTotal].
  int scanned = 0;
  int scanTotal = 0;

  /// Every similar pair up to [kMaxMemeSimilarity], found once per scan;
  /// the groups for the chosen sensitivity follow from them at once.
  List<MemePair> pairs = const [];
  List<String> pairIds = const [];
  ({int sensitivity, List<List<String>> groups})? _groups;

  /// Merging is under way (the button waits).
  bool merging = false;

  /// The check broke off; the page says so and offers to try again.
  bool failed = false;

  List<List<String>> get groups {
    final cached = _groups;
    if (cached != null && cached.sensitivity == sensitivity) {
      return cached.groups;
    }
    final groups = groupsOfPairs(pairIds, pairs, maxDistance: sensitivity);
    _groups = (sensitivity: sensitivity, groups: groups);
    return groups;
  }

  /// Groups marked "gleich" (by first id) and the picture each keeps.
  final keep = <String, String>{};

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan({Map<String, MemePictureInfo> known = const {}}) async {
    try {
      await _read(known);
    } on Object catch (error, stack) {
      // Never an endless "0 of N" (#159): say it, and leave it in the log.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'meme duplicate check',
        ),
      );
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> _read(Map<String, MemePictureInfo> known) async {
    final library = await MemeLibraryAccess.instance.load();
    final set = widget.setId == null ? null : library.sets[widget.setId];
    final list = set == null && widget.setId == null
        // Only pictures of a set: one merged before stays stored until the
        // trash is emptied and would come up again.
        ? [
            for (final id in {
              for (final set in library.sets.values) ...set.imageIds,
            })
              ?library.images[id],
          ]
        : set == null
        ? <MemeImage>[]
        : library.imagesOf(set);
    // Decoding is slow: it runs in the background, in batches for progress.
    // Pictures read before (a rescan after merging) are not read again.
    final found = <String, MemePictureInfo>{};
    final missing = <MemeImage>[];
    for (final image in list) {
      if (known[image.id] case final info?) {
        found[image.id] = info;
      } else {
        missing.add(image);
      }
    }
    if (mounted) {
      setState(() {
        scanned = 0;
        scanTotal = missing.length;
      });
    }
    found.addAll(
      await scanMemePictures(
        missing,
        cancelled: () => !mounted,
        onProgress: (done) {
          if (mounted) setState(() => scanned = done);
        },
      ),
    );
    if (!mounted) return;
    // Keep the order of the list (groups follow it).
    final ordered = {for (final image in list) image.id: ?found[image.id]};
    final pairs = await findSimilarMemePairs(ordered);
    if (mounted) {
      setState(() {
        images = list;
        infos = ordered;
        pairIds = ordered.keys.toList();
        this.pairs = pairs;
        _groups = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final infos = this.infos;
    final byId = {for (final image in images) image.id: image};
    final groups = infos == null ? const <List<String>>[] : this.groups;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('Duplikate suchen')),
        actions: [
          FilledButton(
            key: const ValueKey('meme-duplicates-apply'),
            // Without its own width the stretched theme button has no
            // finite size in the bar.
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: keep.isEmpty || merging ? null : () => _apply(groups),
            child: Text(context.tr('Übernehmen')),
          ),
          const SizedBox(width: QuizmoSpace.sm),
        ],
      ),
      body: failed
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(QuizmoSpace.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.error_outline, size: 40, color: scheme.error),
                    const SizedBox(height: QuizmoSpace.md),
                    Text(
                      context.tr('Die Bilder konnten nicht verglichen werden.'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: QuizmoSpace.md),
                    FilledButton.icon(
                      key: const ValueKey('meme-duplicates-retry'),
                      onPressed: () {
                        setState(() => failed = false);
                        _scan(known: infos ?? const {});
                      },
                      icon: const Icon(Icons.refresh),
                      label: Text(context.tr('Erneut versuchen')),
                    ),
                  ],
                ),
              ),
            )
          : infos == null || merging
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(
                    value: merging || scanTotal == 0
                        ? null
                        : scanned / scanTotal,
                  ),
                  const SizedBox(height: QuizmoSpace.md),
                  Text(
                    merging
                        ? context.tr('Duplikate werden zusammengeführt …')
                        : context.tr('Bilder werden verglichen: {0} von {1}', [
                            scanned,
                            scanTotal,
                          ]),
                  ),
                ],
              ),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                // One readable column, as in the library.
                final side = ((constraints.maxWidth - 960) / 2).clamp(
                  QuizmoSpace.lg,
                  double.infinity,
                );
                return ListView(
                  padding: EdgeInsets.fromLTRB(
                    side,
                    QuizmoSpace.lg,
                    side,
                    QuizmoSpace.xxl,
                  ),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(QuizmoSpace.lg),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              context.tr('Empfindlichkeit: {0}', [sensitivity]),
                              style: theme.textTheme.titleSmall,
                            ),
                            Slider(
                              value: sensitivity.toDouble(),
                              max: 20,
                              divisions: 20,
                              label: '$sensitivity',
                              semanticFormatterCallback: (value) => context.tr(
                                'Empfindlichkeit: {0}',
                                [value.round()],
                              ),
                              onChanged: (value) => setState(() {
                                sensitivity = value.round();
                                keep.clear();
                              }),
                            ),
                            Text(
                              context.tr(
                                '0 findet nur fast gleiche Bilder, höhere Werte auch ähnlichere. Gleiche Bilder (gleiche ID) gibt es ohnehin nur einmal. Nur ausgewählte Gruppen werden zusammengeführt.',
                              ),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: QuizmoSpace.sm),
                    if (groups.isEmpty)
                      EmptyHint(
                        context.tr('Keine ähnlichen Bilder gefunden.'),
                        icon: Icons.check_circle_outline,
                      )
                    else
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton.icon(
                          key: const ValueKey('meme-duplicates-all'),
                          onPressed: () => setState(() {
                            for (final group in groups) {
                              keep[group.first] = recommendedMemeToKeep([
                                for (final id in group) ?byId[id],
                              ], infos);
                            }
                          }),
                          icon: const Icon(Icons.done_all),
                          label: Text(context.tr('Alle auswählen')),
                        ),
                      ),
                    for (final group in groups) ...[
                      const SizedBox(height: QuizmoSpace.sm),
                      _DuplicateGroup(
                        images: [for (final id in group) ?byId[id]],
                        recommended: recommendedMemeToKeep([
                          for (final id in group) ?byId[id],
                        ], infos),
                        keep: keep[group.first],
                        onChanged: (kept) => setState(
                          () => kept == null
                              ? keep.remove(group.first)
                              : keep[group.first] = kept,
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }

  Future<void> _apply(List<List<String>> groups) async {
    final replacements = <String, String>{};
    for (final group in groups) {
      final kept = keep[group.first];
      if (kept == null) continue;
      for (final id in group) {
        if (id != kept) replacements[id] = kept;
      }
    }
    setState(() => merging = true);
    try {
      await MemeLibraryAccess.instance.update(
        (library) => library.replaceImages(replacements),
        quizzes: widget.quizzes,
        followQuizzes: widget.saveQuizzes,
      );
    } finally {
      if (mounted) setState(() => merging = false);
    }
    if (!mounted) return;
    _snack(
      context,
      context.tr('{0} Duplikate zusammengeführt.', [replacements.length]),
    );
    setState(keep.clear);
    // The kept pictures were read already; only the list changed.
    await _scan(known: infos ?? const {});
  }
}

class _DuplicateGroup extends StatelessWidget {
  const _DuplicateGroup({
    required this.images,
    required this.recommended,
    required this.keep,
    required this.onChanged,
  });

  final List<MemeImage> images;
  final String recommended;

  /// The picture kept when the group is marked "gleich"; `null` = not same.
  final String? keep;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          QuizmoSpace.sm,
          QuizmoSpace.xs,
          QuizmoSpace.lg,
          QuizmoSpace.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: keep != null,
              onChanged: (value) =>
                  onChanged(value ?? false ? recommended : null),
              title: Text(
                context.tr('Gleich (zusammenführen)'),
                style: theme.textTheme.titleSmall,
              ),
              subtitle: Text(
                keep == null
                    ? context.tr('Nicht ausgewählt: bleibt unverändert.')
                    : context.tr('Behalten wird das markierte Bild.'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: QuizmoSpace.sm),
              child: Wrap(
                spacing: QuizmoSpace.sm,
                runSpacing: QuizmoSpace.sm,
                children: [
                  for (final image in images)
                    Material(
                      color: keep == image.id
                          ? scheme.surfaceContainerHighest
                          : scheme.surfaceContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(QuizmoRadius.sm),
                        side: BorderSide(
                          width: 2,
                          color: keep == image.id
                              ? scheme.primary
                              : scheme.outlineVariant,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: keep == null ? null : () => onChanged(image.id),
                        child: Padding(
                          padding: const EdgeInsets.all(QuizmoSpace.sm),
                          child: Column(
                            children: [
                              _Thumb(image: image, height: 96),
                              const SizedBox(height: QuizmoSpace.xs),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 176,
                                ),
                                child: Text(
                                  image.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              // Always a line high, so the tiles of a group
                              // do not jump when one is marked.
                              SizedBox(
                                height: 20,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (keep == image.id) ...[
                                      Icon(
                                        Icons.check_circle,
                                        size: 16,
                                        color: scheme.primary,
                                      ),
                                      const SizedBox(width: QuizmoSpace.xs),
                                    ],
                                    Text(
                                      [
                                        if (keep == image.id)
                                          context.tr('Behalten'),
                                        if (image.id == recommended)
                                          context.tr('Beste Qualität'),
                                      ].join(' · '),
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                            fontWeight: keep == image.id
                                                ? FontWeight.w700
                                                : null,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
