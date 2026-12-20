/// Merging meme sets (#198): choose two or more, give the new set a name, see
/// what it will hold and which quizzes play it afterwards.
library;

import 'package:material_ui/material_ui.dart';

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
  late final _name = TextEditingController(text: _suggestion);

  /// Whether the name was typed; until then it follows the choice.
  bool _named = false;

  /// Keeps the name field (focus, cursor) when the keyboard makes the dialog
  /// so low that its parts are laid out differently.
  final _fixedPart = GlobalKey();

  List<MemeSet> get _chosen => [
    for (final set in widget.library.sortedSets)
      if (_ids.contains(set.id)) set,
  ];

  /// The name of the largest chosen set.
  String get _suggestion {
    MemeSet? largest;
    for (final set in _chosen) {
      if (largest == null || set.imageIds.length > largest.imageIds.length) {
        largest = set;
      }
    }
    return largest?.name ?? '';
  }

  void _toggle(String id, bool chosen) => setState(() {
    chosen ? _ids.add(id) : _ids.remove(id);
    if (!_named) _name.text = _suggestion;
  });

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
    final chosen = _chosen;
    final total = chosen.fold(0, (sum, set) => sum + set.imageIds.length);
    final unique = {for (final set in chosen) ...set.imageIds}.length;
    // Chosen sets that add nothing, because another one has all of their
    // templates; of two equal sets only the later one is named.
    final contained = <(MemeSet, MemeSet)>[];
    for (final (index, set) in chosen.indexed) {
      final ids = set.imageIds.toSet();
      for (final (otherIndex, other) in chosen.indexed) {
        if (index == otherIndex || !other.imageIds.toSet().containsAll(ids)) {
          continue;
        }
        if (other.imageIds.length > ids.length || otherIndex < index) {
          contained.add((set, other));
          break;
        }
      }
    }
    final users = [
      for (final quiz in widget.quizzes)
        if (quiz.format case MemeFormat(:final sets)
            when sets.any((ref) => _ids.contains(ref.id)))
          quiz.name,
    ];
    final choice = <Widget>[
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
          onChanged: (value) => _toggle(set.id, value ?? false),
          title: Text(set.name),
          subtitle: Text(context.tr('{0} Vorlagen', [set.imageIds.length])),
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
    ];
    // What is still missing, or what the new set will hold.
    final result = chosen.length < 2
        ? context.tr('Wähle mindestens zwei Sets.')
        : _name.text.trim().isEmpty
        ? context.tr('Gib dem neuen Set einen Namen.')
        : [
            total == unique
                ? context.tr('Das neue Set hat {0} Vorlagen.', [unique])
                : context.tr(
                    'Das neue Set hat {0} Vorlagen. {1} kamen mehrfach vor und sind nur einmal dabei.',
                    [unique, total - unique],
                  ),
            for (final (set, other) in contained.take(2))
              context.tr('„{0}“ steckt schon komplett in „{1}“.', [
                set.name,
                other.name,
              ]),
          ].join(' ');
    final fixed = Column(
      key: _fixedPart,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: QuizmoSpace.md),
        TextField(
          key: const ValueKey('meme-merge-name'),
          controller: _name,
          maxLength: 80,
          decoration: InputDecoration(
            labelText: context.tr('Name des neuen Sets'),
          ),
          onChanged: (_) => setState(() => _named = true),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: QuizmoSpace.sm),
        Semantics(
          liveRegion: true,
          child: Row(
            children: [
              Icon(
                _ready ? Icons.info_outline : Icons.error_outline,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: QuizmoSpace.sm),
              Expanded(
                child: Text(result, key: const ValueKey('meme-merge-result')),
              ),
            ],
          ),
        ),
      ],
    );
    return AlertDialog(
      title: Text(context.tr('Meme-Sets zusammenfassen')),
      content: SizedBox(
        width: 460,
        // Only the sets scroll: name and result stay in sight, however many
        // sets there are. Next to an open keyboard everything scrolls.
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxHeight < 320
              ? SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [fixed, ...choice],
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: choice,
                        ),
                      ),
                    ),
                    fixed,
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
