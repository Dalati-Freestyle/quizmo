/// One meme set on the own server (#260): find templates without text boxes,
/// set the boxes and the crop, rename and remove templates.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../../core/net/meme_library_writer.dart';
import '../../../core/net/meme_server_store.dart';
import '../../common/adaptive_layout.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import '../meme_box_editor.dart';
import '../meme_library_access.dart';
import '../meme_library_ui.dart';
import '../meme_look.dart';
import '../meme_server_access.dart';
import '../meme_template_grid.dart';
import '../meme_view.dart';
import 'server_sets_page.dart' show confirmOnServer;

/// The templates of the set [setId].
class ServerSetPage extends StatefulWidget {
  /// Creates the page.
  const ServerSetPage({
    required this.writer,
    required this.setId,
    required this.name,
    super.key,
  });

  final MemeLibraryWriter writer;
  final String setId;
  final String name;

  @override
  State<ServerSetPage> createState() => _ServerSetPageState();
}

class _ServerSetPageState extends State<ServerSetPage> {
  final _search = TextEditingController();
  String _query = '';
  bool _onlyUntagged = false;
  final _selected = <String>{};

  List<MemeImage>? _images;
  bool _busy = true;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() => _run(() async {});

  /// Runs [work] and shows the set as the server has it then. Returns whether
  /// it went well.
  Future<bool> _run(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    List<MemeImage>? images;
    String? problem;
    try {
      await work();
      images = (await widget.writer.load(widget.setId))?.images;
      if (images == null) problem = 'Der Server hat dieses Set nicht.';
    } on MemeServerException catch (error) {
      problem = error.message;
    } on Object {
      problem = 'Das hat nicht geklappt.';
    }
    if (!mounted) return false;
    setState(() {
      _busy = false;
      _problem = problem;
      if (images != null) {
        _images = images;
        final ids = {for (final image in images) image.id};
        _selected.removeWhere((id) => !ids.contains(id));
      }
    });
    return problem == null;
  }

  /// Sends [edited]; what was drawn is not lost when the server is away.
  Future<void> _send(MemeImage edited) async {
    final ok = await _run(() => widget.writer.editTemplate(edited));
    if (ok) {
      await _keepHere(edited);
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(minutes: 1),
        content: Text(context.tr('Die Änderung ist noch nicht gespeichert.')),
        action: SnackBarAction(
          label: context.tr('Erneut versuchen'),
          onPressed: () {
            if (mounted) unawaited(_send(edited));
          },
        ),
      ),
    );
  }

  /// A picture this device has itself is played with its own boxes: they
  /// follow, or a game here would look as if nothing had happened.
  Future<void> _keepHere(MemeImage edited) async {
    final access = MemeLibraryAccess.instance;
    final own = (await access.load()).images[edited.id];
    if (own == null) return;
    await access.update(
      (library) => switch (library.images[edited.id]) {
        final image? => library.withImage(
          image
              .copyWith(name: edited.name)
              .withLayout(edited.boxes, edited.crop),
        ),
        null => library,
      },
    );
  }

  Future<void> _edit(MemeImage image) async {
    setState(() => _busy = true);
    final MemeImage loaded;
    try {
      loaded = await MemeServerAccess.instance.loadPicture(
        image.id,
        template: image,
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _problem = error is MemeServerException
            ? error.message
            : 'Das hat nicht geklappt.';
      });
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    final edited = await Navigator.of(context).push<MemeImage>(
      MaterialPageRoute(
        builder: (_) => MemeLook(child: MemeBoxEditorPage(image: loaded)),
      ),
    );
    if (edited != null && mounted) await _send(edited);
  }

  Future<void> _rename(MemeImage image) async {
    final name = await askMemeName(
      context,
      title: context.tr('Vorlage umbenennen'),
      initial: image.name,
    );
    if (name != null && mounted) await _send(image.copyWith(name: name));
  }

  Future<void> _removeSelected() async {
    final ids = {..._selected};
    final ok = await confirmOnServer(
      context,
      title: context.tr('{0} Vorlagen vom Server entfernen?', [ids.length]),
      text: context.tr(
        'Sie verschwinden für alle Geräte aus diesem Set und lassen sich nicht wiederherstellen.',
      ),
      action: context.tr('Entfernen'),
    );
    if (!ok || !mounted) return;
    await _run(() => widget.writer.removeTemplates(widget.setId, ids));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final all = _images ?? const <MemeImage>[];
    final images = [
      for (final image in all)
        if ((!_onlyUntagged || !image.isTagged) &&
            memeNameMatches(image.name, _query))
          image,
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name),
        bottom: _busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4),
                child: LinearProgressIndicator(),
              )
            : null,
        actions: [
          if (_selected.isNotEmpty)
            IconButton(
              key: const ValueKey('server-set-remove-selected'),
              tooltip: context.tr('{0} entfernen', [_selected.length]),
              onPressed: _busy ? null : () => unawaited(_removeSelected()),
              icon: Badge(
                backgroundColor: scheme.error,
                textColor: scheme.onError,
                label: Text('${_selected.length}'),
                child: const Icon(Icons.delete_outline),
              ),
            ),
          IconButton(
            tooltip: context.tr('Neu laden'),
            onPressed: _busy ? null : () => unawaited(_load()),
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: QuizmoSpace.sm),
        ],
      ),
      body: MemeServerPictures(
        enabled: true,
        child: MemeTemplateGrid(
          header: [
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(bottom: QuizmoSpace.md),
                child: Semantics(
                  liveRegion: true,
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, size: 20, color: scheme.error),
                      const SizedBox(width: QuizmoSpace.sm),
                      Expanded(
                        child: Text(
                          context.tr(problem),
                          key: const ValueKey('server-set-problem'),
                          style: TextStyle(color: scheme.error),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (all.isNotEmpty)
              MemeTemplateFilter(
                search: _search,
                query: _query,
                onlyUntagged: _onlyUntagged,
                shown: images.length,
                total: all.length,
                onQuery: (value) => setState(() => _query = value),
                onOnlyUntagged: (value) =>
                    setState(() => _onlyUntagged = value),
              )
            else if (_images != null)
              EmptyHint(context.tr('In diesem Set ist keine Vorlage.')),
          ],
          itemCount: images.length,
          itemBuilder: (context, index) => _tile(context, images[index]),
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, MemeImage image) => MemeTemplateTile(
    key: ValueKey('server-template-${image.id}'),
    image: image,
    selected: _selected.contains(image.id),
    preview: _Preview(image: image),
    onEdit: () {
      if (!_busy) unawaited(_edit(image));
    },
    onSelect: (value) => setState(
      () => value ? _selected.add(image.id) : _selected.remove(image.id),
    ),
    action: PopupMenuButton<VoidCallback>(
      enabled: !_busy,
      tooltip: context.tr('Aktionen für {0}', [image.name]),
      onSelected: (action) => action(),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: () => unawaited(_edit(image)),
          child: Text(context.tr('Textfelder bearbeiten')),
        ),
        PopupMenuItem(
          value: () => unawaited(_rename(image)),
          child: Text(context.tr('Umbenennen')),
        ),
      ],
    ),
  );
}

/// The picture with the boxes the server has, loaded when it is on screen.
class _Preview extends StatelessWidget {
  const _Preview({required this.image});
  final MemeImage image;

  @override
  Widget build(BuildContext context) => MemePictureBytes(
    imageId: image.id,
    template: image,
    builder: (context, loaded, status, retry) {
      if (loaded != null && loaded.asset.hasData) {
        return MemeBoxPreview(
          image: loaded.withLayout(image.boxes, image.crop),
        );
      }
      final color = Theme.of(context).colorScheme.onSurfaceVariant;
      return status == MemePictureStatus.loading
          ? Icon(
              Icons.hourglass_empty,
              color: color,
              semanticLabel: context.tr('Lade …'),
            )
          : IconButton(
              tooltip: context.tr('Erneut versuchen'),
              onPressed: retry,
              icon: Icon(Icons.refresh, color: color),
            );
    },
  );
}
