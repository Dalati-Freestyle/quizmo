/// The trash of the quiz library (#108): deleted quizzes can be restored
/// until they are deleted for good.
library;

import 'package:flutter/material.dart';

import '../../../core/data/quiz_history.dart';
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
          if (snapshot.hasError) return Text('${snapshot.error}');
          final trash = snapshot.data?.trash;
          if (trash == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (trash.isEmpty) {
            return Text(context.tr('Der Papierkorb ist leer.'));
          }
          return ListView(
            shrinkWrap: true,
            children: [
              for (final entry in trash)
                ListTile(
                  key: ValueKey('trash-${entry.id}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(entry.name),
                  subtitle: Text(
                    context.tr('Gelöscht am {0}', [
                      MaterialLocalizations.of(context)
                          .formatFullDate(entry.deletedAt.toLocal()),
                    ]),
                  ),
                  trailing: Wrap(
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
      TextButton(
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
