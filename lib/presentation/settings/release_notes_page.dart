/// Settings → "Neuigkeiten" (#151): the patch notes of every version, newest
/// first, in the app language.
///
/// The notes are the files of `release-notes/` in the repository, bundled
/// unchanged as assets, so the page works offline, also in the web player.
/// Loaded deferred from the settings.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/models/app_release.dart';
import '../../core/models/release_notes.dart';
import '../common/quiz_markdown.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// Reads the notes files: asset path → content.
typedef ReleaseNotesLoader = Future<Map<String, String>> Function();

/// The notes files that ship with the app (the `release-notes/` asset
/// folder), whatever versions it holds.
Future<Map<String, String>> loadBundledReleaseNotes() async {
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  return {
    for (final key in manifest.listAssets())
      if (key.startsWith('$kReleaseNotesFolder/'))
        key: await rootBundle.loadString(key),
  };
}

class ReleaseNotesPage extends StatefulWidget {
  const ReleaseNotesPage({
    this.load = loadBundledReleaseNotes,
    this.showDrafts = ReleaseChannel.current == ReleaseChannel.beta,
    super.key,
  });

  /// Overrides where the files come from (tests).
  final ReleaseNotesLoader load;

  /// Whether notes no human approved yet are listed, marked as drafts. Only
  /// beta builds do; production builds show approved notes only.
  final bool showDrafts;

  @override
  State<ReleaseNotesPage> createState() => _ReleaseNotesPageState();
}

class _ReleaseNotesPageState extends State<ReleaseNotesPage> {
  late final Future<Map<String, String>> _files = widget.load();

  Widget _message(BuildContext context, IconData icon, String text) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: scheme.onSurfaceVariant),
            const SizedBox(height: QuizmoSpace.md),
            Text(text, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final german = Localizations.localeOf(context).languageCode == 'de';
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Neuigkeiten'))),
      body: FutureBuilder<Map<String, String>>(
        future: _files,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _message(
              context,
              Icons.error_outline,
              context.tr('Die Neuigkeiten konnten nicht geladen werden.'),
            );
          }
          final files = snapshot.data;
          if (files == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final entries = releaseNotesFor(
            files,
            german: german,
            includeDrafts: widget.showDrafts,
          );
          if (entries.isEmpty) {
            return _message(
              context,
              Icons.article_outlined,
              context.tr('Noch keine Neuigkeiten vorhanden.'),
            );
          }
          return ListView.separated(
            // The column keeps a reading width; the list scrolls edge to edge.
            padding: EdgeInsets.symmetric(
              horizontal: ((MediaQuery.sizeOf(context).width - 720) / 2).clamp(
                QuizmoSpace.lg,
                double.infinity,
              ),
              vertical: QuizmoSpace.xl,
            ),
            itemCount: entries.length,
            separatorBuilder: (_, _) => const SizedBox(height: QuizmoSpace.lg),
            itemBuilder: (context, index) =>
                _ReleaseNotesCard(entry: entries[index]),
          );
        },
      ),
    );
  }
}

/// The notes of one version.
class _ReleaseNotesCard extends StatelessWidget {
  const _ReleaseNotesCard({required this.entry});

  final ReleaseNotesEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final version = entry.version.name;
    return Card(
      key: ValueKey('release-notes-$version'),
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: QuizmoSpace.md,
              runSpacing: QuizmoSpace.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    context.tr('Version {0}', [version]),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                // Icon and word, never colour alone.
                if (entry.draft)
                  DecoratedBox(
                    key: ValueKey('release-notes-draft-$version'),
                    decoration: BoxDecoration(
                      border: Border.all(color: scheme.outline),
                      borderRadius: BorderRadius.circular(QuizmoRadius.md),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: QuizmoSpace.sm,
                        vertical: QuizmoSpace.xs,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ExcludeSemantics(
                            child: Icon(
                              Icons.edit_note,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: QuizmoSpace.xs),
                          Text(
                            context.tr('Entwurf'),
                            style: theme.textTheme.labelLarge,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            if (entry.draft) ...[
              const SizedBox(height: QuizmoSpace.sm),
              Text(
                context.tr(
                  'Diese Neuigkeiten sind ein Entwurf: noch nicht geprüft und bestätigt, sie können sich noch ändern.',
                ),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: QuizmoSpace.md),
            QuizMarkdown(entry.body),
          ],
        ),
      ),
    );
  }
}
