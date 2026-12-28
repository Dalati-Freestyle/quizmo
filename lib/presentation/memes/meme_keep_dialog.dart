/// Asks whether the own picture of a meme goes into the meme library (#206):
/// name, set (an existing or a new one). Only the text boxes go along, never
/// what was written in them.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// What the person chose: the name of the template and its set ([setId]
/// `null`: a new set called [newSetName]).
typedef MemeKeepChoice = ({String name, String? setId, String newSetName});

/// Asks for a template called [name]; `null` when
/// the picture stays out of the library.
Future<MemeKeepChoice?> askToKeepMeme(
  BuildContext context, {
  required MemeLibrary library,
  required String name,
}) => showDialog<MemeKeepChoice>(
  context: context,
  builder: (_) => _MemeKeepDialog(library: library, name: name),
);

class _MemeKeepDialog extends StatefulWidget {
  const _MemeKeepDialog({required this.library, required this.name});

  final MemeLibrary library;
  final String name;

  @override
  State<_MemeKeepDialog> createState() => _MemeKeepDialogState();
}

class _MemeKeepDialogState extends State<_MemeKeepDialog> {
  late final _sets = widget.library.sortedSets;
  late final _name = TextEditingController(text: widget.name);
  final _newSet = TextEditingController();

  /// The chosen set; empty for a new one.
  late String _setId = _sets.firstOrNull?.id ?? '';
  bool _named = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_named) return;
    _named = true;
    _newSet.text = context.tr('Eigene Memes');
  }

  @override
  void dispose() {
    _name.dispose();
    _newSet.dispose();
    super.dispose();
  }

  bool get _ready => _setId.isNotEmpty || _newSet.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('Bild in die Meme-Bibliothek aufnehmen?')),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr(
                'Die Textfelder kommen mit, deine Texte nicht. Beim nächsten Mal sind die Felder schon da.',
              ),
            ),
            const SizedBox(height: QuizmoSpace.lg),
            TextField(
              key: const ValueKey('meme-keep-name'),
              controller: _name,
              decoration: InputDecoration(
                labelText: context.tr('Name der Vorlage'),
              ),
            ),
            const SizedBox(height: QuizmoSpace.md),
            if (_sets.isNotEmpty)
              DropdownButtonFormField<String>(
                key: const ValueKey('meme-keep-set'),
                initialValue: _setId,
                isExpanded: true,
                decoration: InputDecoration(labelText: context.tr('Meme-Set')),
                items: [
                  for (final set in _sets)
                    DropdownMenuItem(
                      value: set.id,
                      child: Text(set.name, overflow: TextOverflow.ellipsis),
                    ),
                  DropdownMenuItem(
                    value: '',
                    child: Text(context.tr('Neues Set anlegen')),
                  ),
                ],
                onChanged: (value) => setState(() => _setId = value ?? ''),
              ),
            if (_setId.isEmpty) ...[
              if (_sets.isNotEmpty) const SizedBox(height: QuizmoSpace.md),
              TextField(
                key: const ValueKey('meme-keep-new-set'),
                controller: _newSet,
                decoration: InputDecoration(
                  labelText: context.tr('Name des neuen Sets'),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        key: const ValueKey('meme-keep-no'),
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.tr('Nein, danke')),
      ),
      FilledButton(
        key: const ValueKey('meme-keep-yes'),
        style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
        onPressed: _ready
            ? () => Navigator.of(context).pop((
                name: _name.text.trim(),
                setId: _setId.isEmpty ? null : _setId,
                newSetName: _newSet.text.trim(),
              ))
            : null,
        child: Text(context.tr('Aufnehmen')),
      ),
    ],
  );
}
