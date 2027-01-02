/// What the person sees of a meme set that lies on this device and on the own
/// server: where it is, how the sync stands, and the questions it asks.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/net/meme_server_store.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_library_access.dart';
import 'meme_server_access.dart';
import 'meme_set_sync.dart';

/// The set of the server that [set] of [library] can be kept in step with:
/// the same one, or one with the same name this device does not have yet.
MemeServerSetInfo? memeSyncPartner(MemeSet set, MemeLibrary library) {
  final access = MemeServerAccess.instance;
  final name = set.name.trim().toLowerCase();
  return access.info(set.id) ??
      access.catalog.value
          .where(
            (other) =>
                other.name.trim().toLowerCase() == name &&
                !library.sets.containsKey(other.id),
          )
          .firstOrNull;
}

/// Says where [set] lies and how its sync stands; `null` on a device that
/// knows no sets of a server.
({IconData icon, String text, bool problem})? memeSetPlace(
  BuildContext context,
  MemeSet set,
  MemeSyncStatus? sync,
) {
  if (sync != null) {
    final unsent = sync.unsent == 0
        ? ''
        : ' · ${context.tr('{0} noch nicht hochgeladen, Schreib-Token fehlt', [sync.unsent])}';
    return switch (sync.phase) {
      MemeSyncPhase.current => (
        icon: unsent.isEmpty
            ? Icons.cloud_done_outlined
            : Icons.cloud_upload_outlined,
        text: '${context.tr('Mit Server abgeglichen')}$unsent',
        problem: false,
      ),
      MemeSyncPhase.working => (
        icon: Icons.cloud_sync_outlined,
        text: sync.total == 0
            ? context.tr('Wird abgeglichen …')
            : context.tr('Wird abgeglichen: {0} von {1}', [
                sync.done,
                sync.total,
              ]),
        problem: false,
      ),
      MemeSyncPhase.waiting => (
        icon: Icons.cloud_queue_outlined,
        text:
            '${context.tr('{0} Bilder warten auf WLAN', [sync.waiting])}$unsent',
        problem: false,
      ),
      MemeSyncPhase.failed => (
        icon: Icons.cloud_off_outlined,
        text: context.tr('Abgleich: {0}', [
          context.tr(sync.problem ?? 'Das hat nicht geklappt.'),
        ]),
        problem: true,
      ),
      MemeSyncPhase.gone => (
        icon: Icons.cloud_off_outlined,
        text: context.tr('Nicht mehr auf dem Server'),
        problem: true,
      ),
    };
  }
  final access = MemeServerAccess.instance;
  if (access.catalog.value.isEmpty) return null;
  return switch (access.info(set.id)) {
    null => (
      icon: Icons.smartphone_outlined,
      text: context.tr('Nur auf diesem Gerät'),
      problem: false,
    ),
    final info when info.versionId == set.versionId => (
      icon: Icons.cloud_outlined,
      text: context.tr('Auf diesem Gerät und auf dem Server'),
      problem: false,
    ),
    final info => (
      icon: Icons.difference_outlined,
      text: context.tr(
        'Auf dem Server liegt ein anderer Stand ({0} Vorlagen)',
        [info.count],
      ),
      problem: true,
    ),
  };
}

/// Rebuilds when the sets of the server or a sync change.
class MemeSyncListener extends StatelessWidget {
  /// Creates the listener.
  const MemeSyncListener({required this.builder, super.key});

  /// Gets the status of every set that is kept in step, by set id.
  final Widget Function(
    BuildContext context,
    Map<String, MemeSyncStatus> status,
  )
  builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      MemeServerAccess.instance.catalog,
      MemeSetSync.instance.status,
    ]),
    builder: (context, _) =>
        builder(context, MemeSetSync.instance.status.value),
  );
}

void _tell(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));

Future<T?> _ask<T>(
  BuildContext context, {
  required String title,
  required String text,
  required List<Widget> Function(void Function(T value) answer) actions,
}) => showDialog<T>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(title),
    content: SizedBox(width: 440, child: Text(text)),
    scrollable: true,
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.tr('Cancel')),
      ),
      ...actions((value) => Navigator.of(context).pop(value)),
    ],
  ),
);

/// Starts keeping [set] in step with [server], after asking what happens to
/// templates only this device has. Returns whether it is on now.
Future<bool> enableMemeSync(
  BuildContext context,
  MemeSet set,
  MemeServerSetInfo server, {
  List<Quiz> quizzes = const [],
  Future<void> Function(List<Quiz> quizzes)? saveQuizzes,
}) async {
  final sync = MemeSetSync.instance;
  try {
    final extra = await sync.countOnlyHere(set.id, server);
    if (!context.mounted) return false;
    var drop = false;
    if (extra > 0) {
      final choice = await _ask<bool>(
        context,
        title: context.tr('„{0}“ mit dem Server abgleichen', [set.name]),
        text: context.tr(
          '{0} Vorlagen gibt es nur auf diesem Gerät. Vielleicht sind sie neu, vielleicht wurden sie auf dem Server gelöscht.',
          [extra],
        ),
        actions: (answer) => [
          TextButton(
            key: const ValueKey('meme-sync-drop'),
            onPressed: () => answer(true),
            child: Text(context.tr('Hier aus dem Set entfernen')),
          ),
          FilledButton(
            key: const ValueKey('meme-sync-keep'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => answer(false),
            child: Text(context.tr('Behalten und hochladen')),
          ),
        ],
      );
      if (choice == null) return false;
      drop = choice;
    }
    await sync.enable(
      set.id,
      server,
      dropOnlyHere: drop,
      quizzes: quizzes,
      followQuizzes: saveQuizzes,
    );
    return true;
  } on MemeServerException catch (error) {
    if (context.mounted) _tell(context, context.tr(error.message));
  } on Object {
    if (context.mounted) _tell(context, context.tr('Das hat nicht geklappt.'));
  }
  return false;
}

/// „Jetzt abgleichen“: asks before pictures are loaded with mobile data.
Future<void> syncMemeSetNow(BuildContext context, String setId) async {
  final sync = MemeSetSync.instance;
  await sync.syncNow(setId);
  final status = sync.status.value[setId];
  if (!context.mounted || status?.phase != MemeSyncPhase.waiting) return;
  final load = await _ask<bool>(
    context,
    title: context.tr('Mit mobilen Daten abgleichen?'),
    text: context.tr(
      'Du bist nicht im WLAN. {0} Bilder müssten übertragen werden.',
      [status!.waiting],
    ),
    actions: (answer) => [
      FilledButton(
        key: const ValueKey('meme-sync-mobile'),
        style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
        onPressed: () => answer(true),
        child: Text(context.tr('Jetzt übertragen')),
      ),
    ],
  );
  if (load ?? false) await sync.syncNow(setId, allowData: true);
}

/// Asks what becomes of the templates that were removed from the set [setId]
/// on this device and are still on the server. Does nothing without any.
Future<void> askRemovedTemplates(BuildContext context, String setId) async {
  final sync = MemeSetSync.instance;
  final library = await MemeLibraryAccess.instance.load();
  final ids = sync.removedHere(setId, library);
  if (ids.isEmpty) return;
  final writes = await sync.mayWrite();
  if (!context.mounted) return;
  final delete = await _ask<bool>(
    context,
    title: context.tr('{0} Vorlagen auch vom Server löschen?', [ids.length]),
    text: context.tr(
      writes
          ? 'Auf diesem Gerät sind sie aus dem Set entfernt. Löschst du sie auch auf dem Server, verschwinden sie für alle und lassen sich nicht wiederherstellen.'
          : 'Auf diesem Gerät sind sie aus dem Set entfernt, auf dem Server liegen sie noch. Zum Löschen fehlt auf diesem Gerät ein Schreib-Token.',
    ),
    actions: (answer) => [
      TextButton(
        key: const ValueKey('meme-sync-bring-back'),
        onPressed: () => answer(false),
        child: Text(context.tr('Zurückholen')),
      ),
      if (writes)
        FilledButton(
          key: const ValueKey('meme-sync-delete'),
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 44),
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () => answer(true),
          child: Text(context.tr('Für alle löschen')),
        ),
    ],
  );
  if (delete == null) return;
  try {
    if (delete) {
      await sync.deleteForAll(setId, ids);
    } else {
      await sync.bringBack(setId, ids);
    }
  } on MemeServerException catch (error) {
    if (context.mounted) _tell(context, context.tr(error.message));
  } on Object {
    if (context.mounted) _tell(context, context.tr('Das hat nicht geklappt.'));
  }
}

/// Which of two different states of a set a party plays.
enum MemeSetChoice {
  /// The one of the server, and this device follows it from now on.
  sync,

  /// The one of the server, this time only.
  server,

  /// The one of this device.
  device,
}

/// Asks which state of [sets] to play: theirs here differs from the one on
/// the server. `null` when cancelled.
Future<MemeSetChoice?> askMemeSetChoice(
  BuildContext context,
  List<(MemeSet, MemeServerSetInfo)> sets,
) => showDialog<MemeSetChoice>(
  context: context,
  builder: (context) {
    final theme = Theme.of(context);
    final wide = FilledButton.styleFrom(minimumSize: const Size.fromHeight(48));
    void answer(MemeSetChoice choice) => Navigator.of(context).pop(choice);
    return AlertDialog(
      title: Text(context.tr('Auf dem Server liegt ein anderer Stand')),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (set, server) in sets) ...[
              Text(set.name, style: theme.textTheme.titleSmall),
              Text(
                context.tr('Dieses Gerät: {0} Vorlagen · Server: {1}', [
                  set.imageIds.length,
                  server.count,
                ]),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: QuizmoSpace.sm),
            ],
            const SizedBox(height: QuizmoSpace.sm),
            if (MemeSetSync.supported) ...[
              FilledButton(
                key: const ValueKey('meme-choice-sync'),
                style: wide,
                autofocus: true,
                onPressed: () => answer(MemeSetChoice.sync),
                child: Text(
                  context.tr('Vom Server nehmen und abgleichen (empfohlen)'),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: QuizmoSpace.sm),
            ],
            OutlinedButton(
              key: const ValueKey('meme-choice-server'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: () => answer(MemeSetChoice.server),
              child: Text(
                context.tr('Nur diesmal vom Server'),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: QuizmoSpace.sm),
            TextButton(
              key: const ValueKey('meme-choice-device'),
              style: TextButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: () => answer(MemeSetChoice.device),
              child: Text(
                context.tr('Stand von diesem Gerät spielen'),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('Cancel')),
        ),
      ],
    );
  },
);
