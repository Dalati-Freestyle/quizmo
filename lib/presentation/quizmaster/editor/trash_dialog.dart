/// The trash of the quiz library (#108): deleted quizzes can be restored
/// until they are deleted for good.
library;

import 'package:material_ui/material_ui.dart';

import '../../../core/data/quiz_history.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import 'quiz_library_cubit.dart';

class TrashDialog extends StatefulWidget {
  const TrashDialog({required this.cubit, super.key});

  final QuizLibraryCubit cubit;

  @override
  State<TrashDialog> createState() => _TrashDialogState();
}

class _TrashDialogState extends State<TrashDialog> {
  late Future<QuizHistory> _history = widget.cubit.history.load();

  void _reload() => setState(() => _history = widget.cubit.history.load());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('Papierkorb')),
    content: SizedBox(
      width: 520,
      child: FutureBuilder<QuizHistory>(
        future: _history,
        builder: (context, snapshot) {
          final scheme = Theme.of(context).colorScheme;
          if (snapshot.hasError) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline, size: 20, color: scheme.error),
                const SizedBox(width: QuizmoSpace.sm),
                Expanded(
                  child: Text(
                    '${snapshot.error}',
                    style: TextStyle(color: scheme.error),
                  ),
                ),
              ],
            );
          }
          final trash = snapshot.data?.trash;
          if (trash == null) {
            return const SizedBox(
              height: 96,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (trash.isEmpty) {
            return Row(
              children: [
                Icon(Icons.delete_outline, color: scheme.outline),
                const SizedBox(width: QuizmoSpace.md),
                Expanded(
                  child: Text(
                    context.tr('Der Papierkorb ist leer.'),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            );
          }
          return ListView(
            shrinkWrap: true,
            children: [
              for (final entry in trash)
                ListTile(
                  key: ValueKey('trash-${entry.id}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    entry.name,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  subtitle: Text(
                    context.tr('Gelöscht am {0}', [
                      MaterialLocalizations.of(context)
                          .formatFullDate(entry.deletedAt.toLocal()),
                    ]),
                  ),
                  trailing: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton(
                        onPressed: () async {
                          await widget.cubit.restoreTrashed(entry);
                          _reload();
                        },
                        child: Text(context.tr('Wiederherstellen')),
                      ),
                      IconButton(
                        tooltip: context.tr('Endgültig löschen'),
                        onPressed: () async {
                          await widget.cubit.purgeTrash(entry);
                          _reload();
                        },
                        icon: const Icon(Icons.delete_forever_outlined),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    ),
    actions: [
      // Emptying cannot be undone: quiet, and in the colour of a deletion.
      TextButton(
        style: TextButton.styleFrom(
          foregroundColor: Theme.of(context).colorScheme.error,
        ),
        onPressed: () async {
          await widget.cubit.purgeTrash();
          _reload();
        },
        child: Text(context.tr('Papierkorb leeren')),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.tr('Schließen')),
      ),
    ],
  );
}
