/// Chooses the meme sets of a Meme-Party from this device's library (#116).
library;

import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import 'meme_library_access.dart';

/// Check boxes for the sets of the library; sets of the quiz that are
/// missing here (or in another version) are named.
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
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<MemeLibrary?>(
    valueListenable: MemeLibraryAccess.instance.library,
    builder: (context, library, _) {
      if (library == null) return const LinearProgressIndicator();
      final chosen = {for (final ref in widget.selected) ref.id: ref};
      final missing = library.missing(widget.selected);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (library.sets.isEmpty)
            Text(
              context.tr(
                'Noch keine Meme-Sets auf diesem Gerät. Importiere sie in der Bibliothek (Menü mit dem Smiley).',
              ),
            ),
          for (final set in library.sortedSets)
            CheckboxListTile(
              key: ValueKey('meme-pick-${set.id}'),
              dense: true,
              value: chosen.containsKey(set.id),
              title: Text(set.name),
              subtitle: Text(context.tr('{0} Vorlagen', [set.imageIds.length])),
              onChanged: (value) => widget.onChanged([
                for (final ref in widget.selected)
                  if (ref.id != set.id) ref,
                if (value ?? false) set.ref,
              ]),
            ),
          for (final ref in missing)
            ListTile(
              dense: true,
              leading: Icon(
                Icons.warning_amber_rounded,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(ref.name),
              subtitle: Text(
                library.sets.containsKey(ref.id)
                    ? context.tr(
                        'Auf diesem Gerät in einer anderen Version. Auswählen übernimmt die vorhandene.',
                      )
                    : context.tr('Fehlt auf diesem Gerät.'),
              ),
              trailing: library.sets.containsKey(ref.id)
                  ? TextButton(
                      onPressed: () => widget.onChanged([
                        for (final other in widget.selected)
                          other.id == ref.id
                              ? library.sets[ref.id]!.ref
                              : other,
                      ]),
                      child: Text(context.tr('Vorhandene verwenden')),
                    )
                  : IconButton(
                      tooltip: context.tr('Set entfernen: {0}', [ref.name]),
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () => widget.onChanged([
                        for (final other in widget.selected)
                          if (other.id != ref.id) other,
                      ]),
                    ),
            ),
        ],
      );
    },
  );
}
