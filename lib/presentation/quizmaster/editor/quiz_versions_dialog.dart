/// Version history of a quiz (#108): every save, newest first, with a short
/// summary of what changed. Restoring one saves it as a new version.
library;

import 'package:flutter/material.dart';

import '../../../core/data/quiz_history.dart';
import '../../l10n/app_localizations.dart';

class QuizVersionsDialog extends StatelessWidget {
  const QuizVersionsDialog({required this.versions, super.key});

  /// Oldest first, as stored.
  final List<QuizVersion> versions;

  String _summary(BuildContext context, VersionChanges changes) {
    String names(List<String> titles) =>
        titles.take(3).map((t) => t.isEmpty ? '…' : '„$t“').join(', ') +
        (titles.length > 3 ? ' …' : '');
    return [
      if (changes.added.isNotEmpty)
        context.tr('{0} neu: {1}', [
          changes.added.length,
          names(changes.added),
        ]),
      if (changes.changed.isNotEmpty)
        context.tr('{0} geändert: {1}', [
          changes.changed.length,
          names(changes.changed),
        ]),
      if (changes.removed.isNotEmpty)
        context.tr('{0} gelöscht: {1}', [
          changes.removed.length,
          names(changes.removed),
        ]),
      if (changes.settings) context.tr('Einstellungen geändert'),
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final newestFirst = versions.reversed.toList();
    return AlertDialog(
      title: Text(context.tr('Versionsverlauf')),
      content: SizedBox(
        width: 520,
        child: newestFirst.isEmpty
            ? Text(
                context.tr(
                  'Noch keine Versionen. Jedes Speichern legt eine an (die letzten 20 bleiben).',
                ),
              )
            : ListView(
                shrinkWrap: true,
                children: [
                  for (final (index, version) in newestFirst.indexed)
                    ListTile(
                      key: ValueKey('version-$index'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${MaterialLocalizations.of(context).formatFullDate(version.at.toLocal())} '
                        '${TimeOfDay.fromDateTime(version.at.toLocal()).format(context)}',
                      ),
                      subtitle: Text(_summary(context, version.changes)),
                      trailing: index == 0
                          ? Text(context.tr('aktuell'))
                          : TextButton(
                              onPressed: () =>
                                  Navigator.of(context).pop(version),
                              child: Text(context.tr('Wiederherstellen')),
                            ),
                    ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('Schließen')),
        ),
      ],
    );
  }
}
