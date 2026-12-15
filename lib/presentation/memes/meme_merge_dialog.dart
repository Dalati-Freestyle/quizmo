/// Merging meme sets (#198): choose two or more, give the new set a name, see
/// what it will hold and which quizzes play it afterwards.
library;

import 'package:flutter/material.dart';

import '../../core/data/meme_import.dart';
import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_library_access.dart';

/// Asks which sets to merge ([preselected] is ticked already) and merges
/// them; Meme-Party quizzes of [quizzes] follow through [saveQuizzes].
Future<void> mergeMemeSets(
  BuildContext context, {
  required List<Quiz> quizzes,
  required Future<void> Function(List<Quiz> changed) saveQuizzes,
  String? preselected,
}) async {
  final library = await MemeLibraryAccess.instance.load();
  if (!context.mounted) return;
  final choice = await showDialog<({Set<String> ids, String name})>(
    context: context,
    builder: (_) => MemeMergeDialog(
      library: library,
      quizzes: quizzes,
      preselected: preselected,
    ),
  );
  if (choice == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final done = context.tr('Meme-Sets zusammengefasst: „{0}“', [choice.name]);
  final failed = context.tr('Speichern fehlgeschlagen.');
  try {
    MemeSet? merged;
    await MemeLibraryAccess.instance.update(
      (library) {
        final (next, set) = library.mergeSets(choice.ids, choice.name);
        merged = set;
        return next;
      },
      quizzes: quizzes,
      followQuizzes: saveQuizzes,
      follow: (quiz, _) => withMergedSets(quiz, choice.ids, merged!.ref),
    );
    messenger.showSnackBar(SnackBar(content: Text(done)));
  } on Exception {
    messenger.showSnackBar(SnackBar(content: Text(failed)));
  }
}

/// The dialog of [mergeMemeSets]; pops with the chosen ids and the name.
class MemeMergeDialog extends StatefulWidget {
  /// Creates the dialog.
  const MemeMergeDialog({
    required this.library,
    required this.quizzes,
    this.preselected,
    super.key,
  });

  final MemeLibrary library;
  final List<Quiz> quizzes;

  /// The set ticked at the start.
  final String? preselected;

  @override
  State<MemeMergeDialog> createState() => _MemeMergeDialogState();
}

class _MemeMergeDialogState extends State<MemeMergeDialog> {
  late final _ids = {?widget.preselected};
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _ready => _ids.length >= 2 && _name.text.trim().isNotEmpty;

  void _submit() {
    if (!_ready) return;
    Navigator.of(context).pop((ids: _ids, name: _name.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final sets = widget.library.sortedSets;
    final chosen = [
      for (final set in sets)
        if (_ids.contains(set.id)) set,
    ];
    final total = chosen.fold(0, (sum, set) => sum + set.imageIds.length);
    final unique = {for (final set in chosen) ...set.imageIds}.length;
    final users = [
      for (final quiz in widget.quizzes)
        if (quiz.format case MemeFormat(:final sets)
            when sets.any((ref) => _ids.contains(ref.id)))
          quiz.name,
    ];
    return AlertDialog(
      title: Text(context.tr('Meme-Sets zusammenfassen')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr(
                  'Alle Vorlagen der gewählten Sets kommen in ein neues Set. Die bisherigen Sets landen unter „Gelöschte Meme-Sets“ und lassen sich wiederherstellen.',
                ),
                style: quiet,
              ),
              const SizedBox(height: QuizmoSpace.md),
              for (final set in sets)
                CheckboxListTile(
                  key: ValueKey('meme-merge-${set.id}'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _ids.contains(set.id),
                  onChanged: (value) => setState(
                    () =>
                        value ?? false ? _ids.add(set.id) : _ids.remove(set.id),
                  ),
                  title: Text(set.name),
                  subtitle: Text(
                    context.tr('{0} Vorlagen', [set.imageIds.length]),
                  ),
                ),
              const SizedBox(height: QuizmoSpace.md),
              TextField(
                key: const ValueKey('meme-merge-name'),
                controller: _name,
                maxLength: 80,
                decoration: InputDecoration(
                  labelText: context.tr('Name des neuen Sets'),
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: QuizmoSpace.sm),
              Semantics(
                liveRegion: true,
                child: Text(
                  chosen.length < 2
                      ? context.tr('Wähle mindestens zwei Sets.')
                      : total == unique
                      ? context.tr('Das neue Set hat {0} Vorlagen.', [unique])
                      : context.tr(
                          'Das neue Set hat {0} Vorlagen. {1} kamen mehrfach vor und sind nur einmal dabei.',
                          [unique, total - unique],
                        ),
                ),
              ),
              if (chosen.length >= 2 && users.isNotEmpty) ...[
                const SizedBox(height: QuizmoSpace.sm),
                Text(
                  context.tr(
                    'Diese Quizze spielen danach das neue Set mit allen Vorlagen: {0}',
                    [users.join(', ')],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('Cancel')),
        ),
        FilledButton(
          key: const ValueKey('meme-merge-apply'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
          onPressed: _ready ? _submit : null,
          child: Text(context.tr('Zusammenfassen')),
        ),
      ],
    );
  }
}
