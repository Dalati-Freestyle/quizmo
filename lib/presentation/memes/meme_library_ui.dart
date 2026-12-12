/// Meme sets in the library (#116): cards, the set page with its templates,
/// importing ZIPs or folders (align, merge, copy, skip; box conflicts; similar
/// pictures), the duplicate check and the ZIP export.
library;

import 'package:flutter/material.dart';

import '../../core/data/meme_archive.dart';
import '../../core/data/meme_box_suggestions.dart';
import '../../core/data/meme_import.dart';
import '../../core/engine/meme_duplicates.dart';
import '../../core/models/models.dart';
import '../common/adaptive_layout.dart';
import '../l10n/app_localizations.dart';
import 'meme_box_editor.dart';
import 'meme_file_transfer.dart';
import 'meme_library_access.dart';

/// Saves quizzes that follow their sets or come with an archive.
typedef SaveQuizzes = Future<void> Function(List<Quiz> quizzes);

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
    final images = library.imagesOf(set);
    final untagged = images.where((image) => !image.isTagged).length;
    final users = [
      for (final quiz in quizzes)
        if (quiz.format case MemeFormat(:final sets)
            when sets.any((ref) => ref.id == set.id))
          quiz.name,
    ];
    return PanelCard(
      key: ValueKey('meme-set-${set.id}'),
      title: set.name,
      icon: Icons.collections_outlined,
      trailing: PopupMenuButton<String>(
        tooltip: context.tr('Aktionen für {0}', [set.name]),
        onSelected: (action) async {
          switch (action) {
            case 'open':
              await openMemeSet(context, set.id, quizzes, saveQuizzes);
            case 'rename':
              await _rename(context);
            case 'export':
              await exportMemeSets(context, [set]);
            case 'check':
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => MemeDuplicateCheckPage(
                    setId: set.id,
                    quizzes: quizzes,
                    saveQuizzes: saveQuizzes,
                  ),
                ),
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
          PopupMenuItem(
            value: 'check',
            child: Text(context.tr('Nach Duplikaten durchsuchen')),
          ),
          PopupMenuItem(value: 'trash', child: Text(context.tr('Löschen'))),
        ],
      ),
      child: InkWell(
        onTap: () => openMemeSet(context, set.id, quizzes, saveQuizzes),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('{0} Vorlagen', [images.length])),
            if (untagged > 0)
              Row(
                children: [
                  const Icon(Icons.label_off_outlined, size: 16),
                  const SizedBox(width: 4),
                  Text(context.tr('{0} ohne Textfelder', [untagged])),
                ],
              ),
            if (users.isNotEmpty)
              Text(
                context.tr('Verwendet in: {0}', [users.join(', ')]),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 8),
            SizedBox(
              height: 56,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final image in images.take(8))
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: _Thumb(image: image, height: 56),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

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
        content: Text(
          users.isEmpty
              ? context.tr(
                  'Das Set kommt in den Papierkorb der Meme-Sets und lässt sich wiederherstellen.',
                )
              : context.tr(
                  'Das Set wird noch verwendet von: {0}. Diese Quizze lassen sich ohne das Set nicht spielen. Das Set kommt in den Papierkorb und lässt sich wiederherstellen.',
                  [users.join(', ')],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.tr('Cancel')),
          ),
          FilledButton(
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
    final bytes = image.asset.bytes;
    if (bytes == null) return SizedBox(width: height, height: height);
    return SizedBox(
      height: height,
      width: height * (image.asset.aspectRatio ?? 1),
      child: Image.memory(
        bytes,
        fit: BoxFit.cover,
        semanticLabel: image.name,
        cacheHeight: (height * 2).round(),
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
    builder: (_) =>
        MemeSetPage(setId: setId, quizzes: quizzes, saveQuizzes: saveQuizzes),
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
    final bytes = encodeMemeArchive(library, current, quiz: quiz);
    final stem = (quiz?.name ?? current.map((s) => s.name).join('-')).trim();
    final safe = stem.replaceAll(RegExp(r'[^a-zA-Z0-9äöüÄÖÜß_-]+'), '-');
    if (!context.mounted) return;
    final saved = await saveMemeZip(
      '${safe.isEmpty ? 'memes' : safe}$memeArchiveExtension',
      bytes,
      dialogTitle: context.tr('Meme-Sets als ZIP exportieren'),
    );
    if (saved && context.mounted) {
      _snack(context, context.tr('Meme-Sets exportiert.'));
    }
  } on Object catch (error) {
    if (context.mounted) {
      _snack(context, context.tr('Export fehlgeschlagen: {0}', ['$error']));
    }
  }
}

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
      if (picked == null) return;
      archive = memeSetsFromFiles(picked.files, fallbackName: picked.name);
    } else {
      final picked = await pickMemeZip(
        dialogTitle: context.tr('Meme-Sets importieren (ZIP)'),
      );
      if (picked == null) return;
      archive = decodeMemeArchive(
        picked.bytes,
        fallbackName: picked.name.replaceAll(
          RegExp(r'(\.quizmo-memes)?\.zip$', caseSensitive: false),
          '',
        ),
      );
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

/// Lets the user decide how [archive] joins the library, then imports it.
Future<void> importMemeArchive(
  BuildContext context,
  MemeArchive archive, {
  required List<Quiz> quizzes,
  SaveQuizzes? saveQuizzes,
}) async {
  final access = MemeLibraryAccess.instance;
  final library = await access.load();
  final plans = planMemeImport(library, archive);
  if (!context.mounted) return;
  final decision = await showDialog<_ImportDecision>(
    context: context,
    builder: (_) => _MemeImportDialog(plans: plans, archive: archive),
  );
  if (decision == null || !context.mounted) return;
  // Merging: similar pictures are only imported when chosen.
  final decisions = {...decision.sets};
  for (final plan in plans) {
    final chosen = decisions[plan.incoming.set.id];
    if (chosen?.mode != MemeSetImportMode.merge) continue;
    final similar = _similarNewPictures(library, plan);
    if (similar.isEmpty) continue;
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _MergeSimilarDialog(similar: similar, library: library),
    );
    if (selected == null || !context.mounted) return;
    decisions[plan.incoming.set.id] = MemeSetDecision(
      mode: MemeSetImportMode.merge,
      excludedImageIds: {
        for (final (image, _) in similar)
          if (!selected.contains(image.id)) image.id,
      },
    );
  }
  final next = await access.update(
    (library) => applyMemeImport(
      library,
      plans,
      decisions: decisions,
      boxChoices: decision.boxes,
    ),
    quizzes: quizzes,
    followQuizzes: saveQuizzes,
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
              'Meme-Sets importiert. Nicht unterstützt (nur PNG, JPEG, WebP): {0}',
              [archive.skipped.take(5).join(', ')],
            ),
    );
  }
}

/// New pictures of [plan] that look like pictures already in the local set,
/// each with its most similar local picture.
List<(MemeImage, MemeImage)> _similarNewPictures(
  MemeLibrary library,
  MemeSetImportPlan plan, {
  int maxDistance = kDefaultMemeSimilarity,
}) {
  final existing = plan.existing;
  if (existing == null) return const [];
  final local = library.imagesOf(existing);
  final infos = <String, MemePictureInfo>{
    for (final image in local) image.id: ?memePictureInfo(image.asset.bytes!),
  };
  final result = <(MemeImage, MemeImage)>[];
  for (final image in plan.incoming.images) {
    if (!plan.newImageIds.contains(image.id)) continue;
    final info = memePictureInfo(image.asset.bytes!);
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
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('Meme-Sets importieren')),
    content: SizedBox(
      width: 640,
      child: ListView(
        shrinkWrap: true,
        children: [
          if (widget.archive.quiz case final quiz?)
            ListTile(
              leading: const Icon(Icons.mood),
              title: Text(context.tr('Meme-Party „{0}“', [quiz.name])),
              subtitle: Text(
                context.tr(
                  'Wird in die Bibliothek übernommen; ein vorhandenes Quiz mit derselben ID bekommt eine neue Version.',
                ),
              ),
            ),
          for (final plan in widget.plans) ...[
            const Divider(),
            _PlanTile(
              plan: plan,
              mode: modes[plan.incoming.set.id]!,
              onMode: (mode) =>
                  setState(() => modes[plan.incoming.set.id] = mode),
            ),
            if (plan.boxConflicts.isNotEmpty &&
                modes[plan.incoming.set.id] != MemeSetImportMode.skip) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        context.tr(
                          '{0} Bilder haben hier andere Textfelder. Welche gelten?',
                          [plan.boxConflicts.length],
                        ),
                      ),
                    ),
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

class _PlanTile extends StatelessWidget {
  const _PlanTile({
    required this.plan,
    required this.mode,
    required this.onMode,
  });

  final MemeSetImportPlan plan;
  final MemeSetImportMode mode;
  final ValueChanged<MemeSetImportMode> onMode;

  @override
  Widget build(BuildContext context) {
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
          title: Text(set.name),
          subtitle: Text(summary),
        ),
        if (!plan.isNew && !plan.unchanged)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final (value, label, help) in [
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
                (
                  MemeSetImportMode.copy,
                  'Als Kopie',
                  'Als eigenes neues Set importieren.',
                ),
                (MemeSetImportMode.skip, 'Überspringen', 'Nicht importieren.'),
              ])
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
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        for (final (value, image, label) in [
          (MemeBoxChoice.local, conflict.local, 'Lokal'),
          (MemeBoxChoice.imported, conflict.imported, 'Importiert'),
        ])
          Expanded(
            child: InkWell(
              onTap: () => onChoice(value),
              child: Container(
                margin: const EdgeInsets.all(4),
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  border: Border.all(
                    width: choice == value ? 3 : 1,
                    color: choice == value
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                child: Column(
                  children: [
                    _BoxPreview(image: image),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          choice == value
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                          size: 18,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          context.tr('{0}: {1} Felder', [
                            context.tr(label),
                            image.boxes.length,
                          ]),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// A small picture with its boxes outlined.
class _BoxPreview extends StatelessWidget {
  const _BoxPreview({required this.image});
  final MemeImage image;
  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: image.asset.aspectRatio ?? 4 / 3,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(image.asset.bytes!, fit: BoxFit.fill),
            for (final box in image.effectiveBoxes)
              Positioned.fromRect(
                rect: Rect.fromLTRB(
                  box.left * size.width,
                  box.top * size.height,
                  box.right * size.width,
                  box.bottom * size.height,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.amber, width: 2),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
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
          ),
          for (final (image, local) in widget.similar)
            CheckboxListTile(
              key: ValueKey('meme-similar-${image.id}'),
              value: selected.contains(image.id),
              onChanged: (value) => setState(
                () =>
                    value! ? selected.add(image.id) : selected.remove(image.id),
              ),
              title: Row(
                children: [
                  _Thumb(image: image, height: 64),
                  const SizedBox(width: 8),
                  const Icon(Icons.compare_arrows),
                  const SizedBox(width: 8),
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
        context.tr('Nicht unterstützt (nur PNG, JPEG, WebP): {0}', [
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
            content: Text(
              context.tr(
                '{0} Bilder passen, {1} davon haben schon Textfelder. Sollen diese überschrieben werden?',
                [matching.length, tagged],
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
      MaterialPageRoute(builder: (_) => MemeBoxEditorPage(image: image)),
    );
    if (edited == null) return;
    // The boxes belong to the picture: no new set version.
    await access.update((library) => library.withImage(edited));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<MemeLibrary?>(
    valueListenable: access.library,
    builder: (context, library, _) {
      final set = library?.sets[widget.setId];
      if (library == null || set == null) {
        return Scaffold(
          appBar: AppBar(),
          body: Center(
            child: Text(context.tr('Das Meme-Set gibt es nicht mehr.')),
          ),
        );
      }
      final images = [
        for (final image in library.imagesOf(set))
          if (!onlyUntagged || !image.isTagged) image,
      ];
      return Scaffold(
        appBar: AppBar(
          title: Text(set.name),
          actions: [
            if (selected.isNotEmpty)
              TextButton.icon(
                key: const ValueKey('meme-set-remove-selected'),
                onPressed: () async {
                  final ids = {...selected};
                  setState(selected.clear);
                  await _update(
                    (library) => library.removeFromSet(widget.setId, ids),
                  );
                },
                icon: const Icon(Icons.delete_outline),
                label: Text(context.tr('{0} entfernen', [selected.length])),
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
              icon: const Icon(Icons.ios_share),
            ),
            TextButton.icon(
              key: const ValueKey('meme-set-add-pictures'),
              onPressed: _addPictures,
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: Text(context.tr('Bilder hinzufügen')),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  key: const ValueKey('meme-filter-untagged'),
                  label: Text(context.tr('Ohne Textfelder')),
                  selected: onlyUntagged,
                  onSelected: (value) => setState(() => onlyUntagged = value),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (images.isEmpty)
              Text(
                onlyUntagged
                    ? context.tr('Alle Vorlagen haben Textfelder.')
                    : context.tr('Noch keine Vorlagen. Füge Bilder hinzu.'),
              ),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final image in images)
                  _TemplateTile(
                    image: image,
                    selected: selected.contains(image.id),
                    onEdit: () => _edit(image),
                    onSelect: (value) => setState(
                      () => value
                          ? selected.add(image.id)
                          : selected.remove(image.id),
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

class _TemplateTile extends StatelessWidget {
  const _TemplateTile({
    required this.image,
    required this.selected,
    required this.onEdit,
    required this.onSelect,
  });

  final MemeImage image;
  final bool selected;
  final VoidCallback onEdit;
  final ValueChanged<bool> onSelect;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 200,
    child: Card(
      key: ValueKey('meme-template-${image.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onEdit,
            child: _BoxPreview(image: image),
          ),
          Row(
            children: [
              Checkbox(
                value: selected,
                onChanged: (value) => onSelect(value ?? false),
                semanticLabel: context.tr('{0} auswählen', [image.name]),
              ),
              Expanded(
                child: Text(
                  image.name.isEmpty ? context.tr('Vorlage') : image.name,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Tooltip(
                message: image.isTagged
                    ? context.tr('{0} Textfelder', [image.boxes.length])
                    : context.tr('Ohne Textfelder (oben/unten)'),
                child: Icon(
                  image.isTagged
                      ? Icons.label_outline
                      : Icons.label_off_outlined,
                  size: 18,
                ),
              ),
              IconButton(
                tooltip: context.tr('Textfelder bearbeiten'),
                icon: const Icon(Icons.edit_outlined),
                onPressed: onEdit,
              ),
            ],
          ),
        ],
      ),
    ),
  );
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

  /// Groups marked "gleich" (by first id) and the picture each keeps.
  final keep = <String, String>{};

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    final library = await MemeLibraryAccess.instance.load();
    final set = widget.setId == null ? null : library.sets[widget.setId];
    final list = set == null && widget.setId == null
        ? library.images.values.toList()
        : set == null
        ? <MemeImage>[]
        : library.imagesOf(set);
    // Decoding takes a moment; yield between pictures.
    final found = <String, MemePictureInfo>{};
    for (final image in list) {
      await Future<void>.delayed(Duration.zero);
      if (memePictureInfo(image.asset.bytes!) case final info?) {
        found[image.id] = info;
      }
    }
    if (mounted) {
      setState(() {
        images = list;
        infos = found;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final infos = this.infos;
    final byId = {for (final image in images) image.id: image};
    final groups = infos == null
        ? const <List<String>>[]
        : similarMemeGroups(infos, maxDistance: sensitivity);
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('Duplikate suchen')),
        actions: [
          TextButton(
            key: const ValueKey('meme-duplicates-all'),
            onPressed: () => setState(() {
              for (final group in groups) {
                keep[group.first] = recommendedMemeToKeep([
                  for (final id in group) ?byId[id],
                ], infos!);
              }
            }),
            child: Text(context.tr('Alle auswählen')),
          ),
          FilledButton(
            key: const ValueKey('meme-duplicates-apply'),
            onPressed: keep.isEmpty ? null : () => _apply(groups),
            child: Text(context.tr('Übernehmen')),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: infos == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(context.tr('Empfindlichkeit: {0}', [sensitivity])),
                Slider(
                  value: sensitivity.toDouble(),
                  max: 20,
                  divisions: 20,
                  label: '$sensitivity',
                  semanticFormatterCallback: (value) =>
                      context.tr('Empfindlichkeit: {0}', [value.round()]),
                  onChanged: (value) => setState(() {
                    sensitivity = value.round();
                    keep.clear();
                  }),
                ),
                Text(
                  context.tr(
                    '0 findet nur fast gleiche Bilder, höhere Werte auch ähnlichere. Gleiche Bilder (gleiche ID) gibt es ohnehin nur einmal. Nur ausgewählte Gruppen werden zusammengeführt.',
                  ),
                ),
                const SizedBox(height: 12),
                if (groups.isEmpty)
                  Text(context.tr('Keine ähnlichen Bilder gefunden.')),
                for (final group in groups)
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
    await MemeLibraryAccess.instance.update(
      (library) => library.replaceImages(replacements),
      quizzes: widget.quizzes,
      followQuizzes: widget.saveQuizzes,
    );
    if (!mounted) return;
    _snack(
      context,
      context.tr('{0} Duplikate zusammengeführt.', [replacements.length]),
    );
    setState(keep.clear);
    await _scan();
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
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: keep != null,
            onChanged: (value) =>
                onChanged(value ?? false ? recommended : null),
            title: Text(context.tr('Gleich (zusammenführen)')),
            subtitle: Text(
              keep == null
                  ? context.tr('Nicht ausgewählt: bleibt unverändert.')
                  : context.tr('Behalten wird das markierte Bild.'),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final image in images)
                InkWell(
                  onTap: keep == null ? null : () => onChanged(image.id),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      border: Border.all(
                        width: keep == image.id ? 3 : 1,
                        color: keep == image.id
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    child: Column(
                      children: [
                        _Thumb(image: image, height: 96),
                        Text(
                          [
                            if (keep == image.id) '✓ ${context.tr('Behalten')}',
                            if (image.id == recommended)
                              context.tr('Beste Qualität'),
                          ].join(' · '),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}
