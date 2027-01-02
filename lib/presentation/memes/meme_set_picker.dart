/// Chooses the meme sets of a Meme-Party from this device's library (#116)
/// and, on a server that has some, from the sets on the server.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/net/meme_server_store.dart';
import '../common/adaptive_layout.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_library_access.dart';
import 'meme_server_access.dart';
import 'meme_set_sync.dart';
import 'meme_sync_ui.dart';
import 'meme_view.dart' show MemeStill;

/// Check boxes for the sets of the library and the sets on the server
/// (marked with a cloud; nobody has to hold them); sets of the quiz that
/// are missing here (or in another version) and not on the server are
/// named.
class MemeSetPicker extends StatefulWidget {
  /// Creates the picker for [selected].
  const MemeSetPicker({
    required this.selected,
    required this.onChanged,
    super.key,
  });

  /// The sets currently chosen.
  final List<MemeSetRef> selected;

  /// Receives the new choice.
  final ValueChanged<List<MemeSetRef>> onChanged;

  @override
  State<MemeSetPicker> createState() => _MemeSetPickerState();
}

class _MemeSetPickerState extends State<MemeSetPicker> {
  @override
  void initState() {
    super.initState();
    MemeLibraryAccess.instance.load().ignore();
    MemeSetSync.instance.start().ignore();
    // Without a server or its key this stays empty and nothing shows.
    MemeServerAccess.instance.loadCatalog().ignore();
  }

  @override
  Widget build(BuildContext context) => MemeSyncListener(
    builder: (context, sync) =>
        _picker(context, MemeServerAccess.instance.catalog.value, sync),
  );

  Widget _picker(
    BuildContext context,
    List<MemeServerSetInfo> catalog,
    Map<String, MemeSyncStatus> sync,
  ) => ValueListenableBuilder<MemeLibrary?>(
    valueListenable: MemeLibraryAccess.instance.library,
    builder: (context, library, _) {
      if (library == null) return const LinearProgressIndicator();
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final quiet = theme.textTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
      );
      final chosen = {for (final ref in widget.selected) ref.id: ref};
      final onServer = {for (final set in catalog) set.id: set};
      // A set the server plays is not missing, whatever this device holds.
      final missing = [
        for (final ref in library.missing(widget.selected))
          if (!memeSetPlaysFromServer(
            ref,
            library,
            onServer[ref.id]?.versionId,
          ))
            ref,
      ];
      final serverOnly = [
        for (final set in catalog)
          if (!library.sets.containsKey(set.id)) set,
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (library.sets.isEmpty && catalog.isEmpty)
            EmptyHint(
              context.tr(
                'Noch keine Meme-Sets auf diesem Gerät. Importiere sie in der Bibliothek (Menü mit dem Smiley).',
              ),
              icon: Icons.mood,
            ),
          for (final set in library.sortedSets)
            CheckboxListTile(
              key: ValueKey('meme-pick-${set.id}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: chosen.containsKey(set.id),
              title: Text(set.name, style: theme.textTheme.titleSmall),
              // Where it lies, so a set here and one on the server with the
              // same name are easy to tell apart.
              subtitle: Text(
                [
                  context.tr('{0} Vorlagen', [set.imageIds.length]),
                  ?memeSetPlace(context, set, sync[set.id])?.text,
                ].join(' · '),
                style: quiet,
              ),
              // A look into the set: its first pictures.
              secondary: _SetPeek(images: library.imagesOf(set)),
              onChanged: (value) => widget.onChanged([
                for (final ref in widget.selected)
                  if (ref.id != set.id) ref,
                if (value ?? false) set.ref,
              ]),
            ),
          // Sets that live on the server: a cloud and the words say so. No
          // pictures here, nothing of the set is loaded for the choice.
          for (final set in serverOnly)
            CheckboxListTile(
              key: ValueKey('meme-pick-server-${set.id}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: chosen.containsKey(set.id),
              title: Text(set.name, style: theme.textTheme.titleSmall),
              subtitle: Text(
                [
                  context.tr('{0} Vorlagen', [set.count]),
                  context.tr('Nur auf dem Server'),
                ].join(' · '),
                style: quiet,
              ),
              secondary: ExcludeSemantics(
                child: Icon(
                  Icons.cloud_outlined,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              onChanged: (value) => widget.onChanged([
                for (final ref in widget.selected)
                  if (ref.id != set.id) ref,
                if (value ?? false) set.ref,
              ]),
            ),
          ValueListenableBuilder<String?>(
            valueListenable: MemeServerAccess.instance.problem,
            builder: (context, problem, _) => problem == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: QuizmoSpace.xs),
                    child: Row(
                      key: const ValueKey('meme-pick-server-problem'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ExcludeSemantics(
                          child: Icon(
                            Icons.cloud_off_outlined,
                            size: 20,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: QuizmoSpace.sm),
                        Expanded(
                          child: Text(
                            context.tr('Sets vom Server: {0}', [
                              context.tr(problem),
                            ]),
                            style: quiet,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          // Sets the quiz names but this device cannot play: a problem, so
          // each stands out with icon and words on its own ground.
          for (final ref in missing) ...[
            const SizedBox(height: QuizmoSpace.sm),
            DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(QuizmoRadius.sm),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  QuizmoSpace.md,
                  QuizmoSpace.sm,
                  QuizmoSpace.xs,
                  QuizmoSpace.sm,
                ),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: QuizmoSpace.sm,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 20,
                          color: scheme.onErrorContainer,
                        ),
                        const SizedBox(width: QuizmoSpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                ref.name,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: scheme.onErrorContainer,
                                ),
                              ),
                              Text(
                                library.sets.containsKey(ref.id)
                                    ? context.tr(
                                        'Auf diesem Gerät in einer anderen Version. Auswählen übernimmt die vorhandene.',
                                      )
                                    : context.tr('Fehlt auf diesem Gerät.'),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onErrorContainer,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!library.sets.containsKey(ref.id))
                          IconButton(
                            tooltip: context.tr('Set entfernen: {0}', [
                              ref.name,
                            ]),
                            color: scheme.onErrorContainer,
                            icon: const Icon(Icons.remove_circle_outline),
                            onPressed: () => widget.onChanged([
                              for (final other in widget.selected)
                                if (other.id != ref.id) other,
                            ]),
                          ),
                      ],
                    ),
                    // On its own line: next to the long text it has no room
                    // in a narrow panel.
                    if (library.sets.containsKey(ref.id))
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: scheme.onErrorContainer,
                        ),
                        onPressed: () => widget.onChanged([
                          for (final other in widget.selected)
                            other.id == ref.id
                                ? library.sets[ref.id]!.ref
                                : other,
                        ]),
                        child: Text(context.tr('Vorhandene verwenden')),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      );
    },
  );
}

/// The first pictures of a set, small, as decoration of its line.
class _SetPeek extends StatelessWidget {
  const _SetPeek({required this.images});

  final List<MemeImage> images;

  static const double _size = 36;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final image in images.take(3))
          if (image.asset.hasData)
            Padding(
              padding: const EdgeInsets.only(left: QuizmoSpace.xs),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(QuizmoRadius.sm),
                child: SizedBox(
                  width: _size,
                  height: _size,
                  child: MemeStill(
                    image: image,
                    fit: BoxFit.cover,
                    cacheHeight: (_size * 2).round(),
                  ),
                ),
              ),
            ),
      ],
    ),
  );
}
