/// The meme sets on the own server as an app with a write token changes them
/// (#260): upload own sets, rename and remove sets, clean up.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/data/meme_store_writer.dart' show MemeStoreCatalogEntry;
import '../../../core/models/models.dart';
import '../../../core/net/meme_library_writer.dart';
import '../../../core/net/meme_server_store.dart';
import '../../common/adaptive_layout.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import '../meme_library_access.dart';
import '../meme_library_ui.dart' show askMemeName;
import '../meme_look.dart';
import '../meme_server_access.dart';
import 'server_set_page.dart';

/// Opens the sets of the server behind [writer], which is closed at the end.
Future<void> openServerSets(
  BuildContext context,
  MemeLibraryWriter writer,
) async {
  try {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MemeLook(child: ServerSetsPage(writer: writer)),
      ),
    );
  } finally {
    writer.close();
  }
}

/// Asks before something disappears from the server.
Future<bool> confirmOnServer(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        return AlertDialog(
          title: Text(title),
          content: SizedBox(width: 420, child: Text(text)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              key: const ValueKey('server-confirm'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 44),
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(action),
            ),
          ],
        );
      },
    ) ??
    false;

/// The list of the sets.
class ServerSetsPage extends StatefulWidget {
  /// Creates the page.
  const ServerSetsPage({required this.writer, super.key});

  final MemeLibraryWriter writer;

  @override
  State<ServerSetsPage> createState() => _ServerSetsPageState();
}

class _ServerSetsPageState extends State<ServerSetsPage> {
  List<MemeStoreCatalogEntry>? _sets;
  MemeLibrarySpace? _space;

  /// What is being done right now (translated), `null` when nothing is.
  String? _busy;
  (int, int)? _progress;
  bool _uploading = false;
  bool _cancelled = false;

  /// How the last step ended (translated).
  String? _message;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_reload()));
  }

  @override
  void dispose() {
    // Whoever leaves stops the upload; it goes on from there next time.
    _cancelled = true;
    super.dispose();
  }

  Future<void> _reload() =>
      _run(context.tr('Lade die Sets …'), () async => null);

  /// Runs [work], then reads the list again. [work] returns what to say.
  Future<void> _run(String label, Future<String?> Function() work) async {
    if (_busy != null || !mounted) return;
    setState(() {
      _busy = label;
      _message = null;
      _failed = false;
    });
    String? message;
    var failed = false;
    try {
      message = await work();
      final sets = await widget.writer.sets();
      final space = await widget.writer.space();
      if (mounted) {
        _sets = sets;
        _space = space;
      }
      // Pickers and games read their own list.
      await MemeServerAccess.instance.loadCatalog(refresh: true);
    } on MemeServerException catch (error) {
      failed = true;
      if (mounted) message = context.tr(error.message);
    } on Object {
      failed = true;
      if (mounted) message = context.tr('Das hat nicht geklappt.');
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      _progress = null;
      _uploading = false;
      _message = message;
      _failed = failed;
    });
  }

  Future<void> _upload() async {
    final library = await MemeLibraryAccess.instance.load();
    if (!mounted) return;
    final set = await showDialog<MemeSet>(
      context: context,
      builder: (context) => _SetPicker(library: library),
    );
    if (set == null || !mounted) return;
    final title = context.tr('Lade „{0}“ hoch …', [set.name]);
    final ready = context.tr('„{0}“ liegt jetzt auf dem Server.', [set.name]);
    final stopped = context.tr(
      'Hochladen abgebrochen. Beim nächsten Mal geht es dort weiter.',
    );
    _cancelled = false;
    _uploading = true;
    await _run(title, () async {
      final complete = await widget.writer.upload(
        set,
        library.imagesOf(set),
        onProgress: (done, total) {
          if (mounted) setState(() => _progress = (done, total));
        },
        cancelled: () => _cancelled,
      );
      return complete ? ready : stopped;
    });
  }

  Future<void> _rename(MemeStoreCatalogEntry set) async {
    final name = await askMemeName(
      context,
      title: context.tr('Meme-Set umbenennen'),
      initial: set.name,
    );
    if (name == null || !mounted) return;
    await _run(context.tr('Speichere …'), () async {
      await widget.writer.renameSet(set.id, name);
      return null;
    });
  }

  Future<void> _remove(MemeStoreCatalogEntry set) async {
    final ok = await confirmOnServer(
      context,
      title: context.tr('„{0}“ vom Server löschen?', [set.name]),
      text: context.tr(
        'Das Set verschwindet für alle Geräte und lässt sich nicht wiederherstellen. Sets auf deinen Geräten bleiben.',
      ),
      action: context.tr('Löschen'),
    );
    if (!ok || !mounted) return;
    await _run(context.tr('Lösche …'), () async {
      await widget.writer.removeSet(set.id);
      return null;
    });
  }

  Future<void> _cleanUp() async {
    final nothing = context.tr('Es gab nichts aufzuräumen.');
    String done(int removed, int later) => later == 0
        ? context.tr('Aufgeräumt. Entfernte Dateien: {0}.', [removed])
        : context.tr(
            'Aufgeräumt. Entfernte Dateien: {0}. Noch zu neu: {1}, versuch es morgen wieder.',
            [removed, later],
          );
    await _run(context.tr('Räume auf …'), () async {
      final (:removed, :later) = await widget.writer.cleanUp();
      if (!mounted) return null;
      return removed + later == 0 ? nothing : done(removed, later);
    });
  }

  Future<void> _open(MemeStoreCatalogEntry set) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MemeLook(
          child: ServerSetPage(
            writer: widget.writer,
            setId: set.id,
            name: set.name,
          ),
        ),
      ),
    );
    if (mounted) await _reload();
  }

  String _gigabytes(int bytes) {
    final text = (bytes / (1024 * 1024 * 1024)).toStringAsFixed(1);
    return Localizations.localeOf(context).languageCode == 'de'
        ? text.replaceFirst('.', ',')
        : text;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final idle = _busy == null;
    final sets = _sets;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('Meme-Sets auf dem Server')),
        actions: [
          IconButton(
            key: const ValueKey('server-sets-reload'),
            tooltip: context.tr('Neu laden'),
            onPressed: idle ? () => unawaited(_reload()) : null,
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: QuizmoSpace.sm),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(QuizmoSpace.lg),
            children: [
              Wrap(
                spacing: QuizmoSpace.sm,
                runSpacing: QuizmoSpace.sm,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('server-sets-upload'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 44),
                    ),
                    onPressed: idle ? () => unawaited(_upload()) : null,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: Text(context.tr('Set hochladen')),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('server-sets-clean-up'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                    ),
                    onPressed: idle ? () => unawaited(_cleanUp()) : null,
                    icon: const Icon(Icons.cleaning_services_outlined),
                    label: Text(context.tr('Speicher aufräumen')),
                  ),
                ],
              ),
              if (_space case final space?) ...[
                const SizedBox(height: QuizmoSpace.sm),
                Text(
                  context.tr('{0} von {1} GB belegt', [
                    _gigabytes(space.used),
                    _gigabytes(space.limit),
                  ]),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (_busy case final busy?) ...[
                const SizedBox(height: QuizmoSpace.lg),
                Text(switch (_progress) {
                  (final done, final total) => context.tr('{0} {1} von {2}', [
                    busy,
                    done,
                    total,
                  ]),
                  null => busy,
                }, key: const ValueKey('server-sets-busy')),
                const SizedBox(height: QuizmoSpace.xs),
                LinearProgressIndicator(
                  value: switch (_progress) {
                    (final done, final total) when total > 0 => done / total,
                    _ => null,
                  },
                ),
                if (_uploading)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      key: const ValueKey('server-sets-cancel'),
                      onPressed: () => _cancelled = true,
                      child: Text(context.tr('Cancel')),
                    ),
                  ),
              ],
              if (_message case final message?) ...[
                const SizedBox(height: QuizmoSpace.lg),
                Semantics(
                  liveRegion: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _failed
                            ? Icons.error_outline
                            : Icons.check_circle_outline,
                        size: 20,
                        color: _failed ? scheme.error : scheme.onSurface,
                      ),
                      const SizedBox(width: QuizmoSpace.sm),
                      Expanded(
                        child: Text(
                          message,
                          key: const ValueKey('server-sets-message'),
                          style: TextStyle(
                            color: _failed ? scheme.error : scheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: QuizmoSpace.lg),
              if (sets != null && sets.isEmpty)
                EmptyHint(
                  context.tr('Auf dem Server liegt noch kein Set.'),
                  icon: Icons.cloud_outlined,
                ),
              for (final set in sets ?? const <MemeStoreCatalogEntry>[])
                Card(
                  key: ValueKey('server-set-${set.id}'),
                  margin: const EdgeInsets.only(bottom: QuizmoSpace.sm),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    enabled: idle,
                    onTap: () => unawaited(_open(set)),
                    title: Text(set.name),
                    subtitle: Text(context.tr('{0} Vorlagen', [set.count])),
                    trailing: PopupMenuButton<VoidCallback>(
                      enabled: idle,
                      tooltip: context.tr('Aktionen für {0}', [set.name]),
                      onSelected: (action) => action(),
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: () => unawaited(_open(set)),
                          child: Text(context.tr('Öffnen')),
                        ),
                        PopupMenuItem(
                          value: () => unawaited(_rename(set)),
                          child: Text(context.tr('Umbenennen')),
                        ),
                        const PopupMenuDivider(),
                        PopupMenuItem(
                          value: () => unawaited(_remove(set)),
                          child: Text(
                            context.tr('Löschen'),
                            style: TextStyle(color: scheme.error),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SetPicker extends StatelessWidget {
  const _SetPicker({required this.library});
  final MemeLibrary library;

  @override
  Widget build(BuildContext context) {
    final sets = [
      for (final set in library.sortedSets)
        if (set.imageIds.isNotEmpty) set,
    ];
    return AlertDialog(
      title: Text(context.tr('Welches Set hochladen?')),
      content: SizedBox(
        width: 420,
        child: sets.isEmpty
            ? Text(context.tr('Auf diesem Gerät ist kein Set mit Vorlagen.'))
            : ListView(
                shrinkWrap: true,
                children: [
                  for (final set in sets)
                    ListTile(
                      key: ValueKey('upload-set-${set.id}'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(set.name),
                      subtitle: Text(
                        context.tr('{0} Vorlagen', [set.imageIds.length]),
                      ),
                      onTap: () => Navigator.of(context).pop(set),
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
  }
}
