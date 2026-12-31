/// "Meme erstellen" in the main menu (#206): choose a template from the meme
/// library (on the hosted website also from the sets of the server) or an own
/// picture, then caption it in the [MemeCreatorEditor].
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/data/meme_archive.dart';
import '../../core/models/models.dart';
import '../../core/net/meme_server_store.dart';
import '../common/adaptive_layout.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../quizmaster/editor/quiz_history_access.dart';
import '../quizmaster/editor/quiz_library_cubit.dart';
import '../quizmaster/editor/quiz_library_repository.dart';
import 'meme_creator_editor.dart';
import 'meme_file_transfer.dart';
import 'meme_library_access.dart';
import 'meme_library_ui.dart';
import 'meme_look.dart';
import 'meme_server_access.dart';
import 'meme_view.dart';

/// The page in the look of the meme library, for the main menu.
Widget memeCreator() => const MemeLook(child: MemeCreatorPage());

/// Chooses what the meme is made of.
class MemeCreatorPage extends StatefulWidget {
  /// Opens the choice.
  const MemeCreatorPage({this.pick, this.save, this.quizLibrary, super.key});

  /// Replaces the picture picker (tests).
  @visibleForTesting
  final Future<PickedMemeFile?> Function()? pick;

  /// Replaces the save dialog (tests).
  @visibleForTesting
  final MemeSaver? save;

  /// Replaces the quiz library of the device (tests).
  @visibleForTesting
  final QuizLibraryCubit? quizLibrary;

  @override
  State<MemeCreatorPage> createState() => _MemeCreatorPageState();
}

class _MemeCreatorPageState extends State<MemeCreatorPage> {
  final search = TextEditingController();
  String query = '';

  /// The chosen set, `null` for every template.
  String? setId;

  /// Sets of the server this device does not hold, as they arrive.
  final serverSets = <MemeServerSet>[];
  bool loadingServer = false;
  bool serverFailed = false;
  bool libraryFailed = false;

  /// Only opened when something needs it.
  QuizLibraryCubit? _ownQuizLibrary;
  QuizLibraryCubit quizLibrary() =>
      widget.quizLibrary ??
      (_ownQuizLibrary ??= QuizLibraryCubit(
        repository: createQuizRepository(),
        history: historyFor(null),
      ));

  MemeLibraryAccess get access => MemeLibraryAccess.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    search.dispose();
    unawaited(_ownQuizLibrary?.close());
    super.dispose();
  }

  Future<void> _load() async {
    final MemeLibrary library;
    try {
      library = await access.load();
    } on Object {
      if (mounted) setState(() => libraryFailed = true);
      return;
    }
    final server = MemeServerAccess.instance;
    if (await server.ready() == null || !mounted) return;
    setState(() {
      loadingServer = true;
      serverFailed = false;
    });
    // Only names and boxes; a picture is loaded when its tile is on screen.
    for (final info in await server.loadCatalog()) {
      if (library.sets.containsKey(info.id) ||
          serverSets.any((set) => set.id == info.id)) {
        continue;
      }
      try {
        await server.loadSets([info.ref], library);
      } on MemeServerSetFailure {
        serverFailed = true;
      }
      if (!mounted) return;
      final set = server.loadedSets[info.id];
      if (set != null) setState(() => serverSets.add(set));
    }
    if (mounted) setState(() => loadingServer = false);
  }

  Future<PickedMemeFile?> _pickPicture() async {
    final file = await FilePicker.pickFile(type: FileType.image);
    return file == null
        ? null
        : (name: file.name, bytes: await file.readAsBytes());
  }

  Future<void> _ownPicture() async {
    MemeImage? picture;
    try {
      final file = await (widget.pick ?? _pickPicture)();
      if (file == null) return;
      picture = memeSetsFromFiles({
        file.name: file.bytes,
      }, fallbackName: 'x').sets.firstOrNull?.images.firstOrNull;
      if (picture != null) {
        // What cannot be drawn cannot become a meme either.
        (await ui.instantiateImageCodec(file.bytes)).dispose();
      }
    } on Object {
      picture = null;
    }
    if (!mounted) return;
    if (picture == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr(
              'Dieses Bild lässt sich nicht verwenden. Es gehen PNG, JPEG, WebP und GIF.',
            ),
          ),
        ),
      );
      return;
    }
    // A picture that is in the library comes with its boxes there.
    final id = picture.id;
    final library = access.library.value;
    final inSet =
        library?.sets.values.any((set) => set.imageIds.contains(id)) ?? false;
    _open(library?.images[id] ?? picture, own: !inSet);
  }

  void _open(MemeImage template, {bool own = false}) => unawaited(
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MemeLook(
          child: MemeCreatorEditor(
            template: template,
            own: own,
            quizLibrary: quizLibrary,
            // ignore: invalid_use_of_visible_for_testing_member
            save: widget.save,
          ),
        ),
      ),
    ),
  );

  Future<void> _import() async {
    final quizzes = quizLibrary();
    await quizzes.load();
    if (!mounted) return;
    await importMemeFiles(
      context,
      quizzes: quizzes.state.quizzes,
      saveQuizzes: quizzes.saveVersions,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('Meme erstellen'))),
    body: ValueListenableBuilder<MemeLibrary?>(
      valueListenable: access.library,
      builder: (context, library, _) => library != null
          ? _choice(context, library)
          : Center(
              child: libraryFailed
                  ? Padding(
                      padding: const EdgeInsets.all(QuizmoSpace.xl),
                      child: EmptyHint(
                        context.tr(
                          'Die Meme-Bibliothek lässt sich nicht öffnen.',
                        ),
                        icon: Icons.error_outline,
                      ),
                    )
                  : const CircularProgressIndicator(),
            ),
    ),
  );

  Widget _choice(BuildContext context, MemeLibrary library) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final local = library.sortedSets;
    // A set that was imported meanwhile is shown from this device.
    final remote = [
      for (final set in serverSets)
        if (!library.sets.containsKey(set.id)) set,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final chosen =
        local.any((set) => set.id == setId) ||
            remote.any((set) => set.id == setId)
        ? setId
        : null;
    // Every template once, however many sets hold it; the own copy wins.
    final templates = {
      for (final set in local)
        if (chosen == null || chosen == set.id)
          for (final image in library.imagesOf(set)) image.id: image,
      for (final set in remote)
        if (chosen == null || chosen == set.id)
          for (final image in set.images)
            image.id: library.images[image.id] ?? image,
    }.values.toList();
    final shown = [
      for (final image in templates)
        if (memeNameMatches(image.name, query)) image,
    ];
    final own = OutlinedButton.icon(
      key: const ValueKey('meme-creator-own'),
      onPressed: _ownPicture,
      icon: const Icon(Icons.add_photo_alternate_outlined),
      label: Text(context.tr('Eigenes Bild verwenden')),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = QuizmoSpace.md;
        final inner = constraints.maxWidth - 2 * QuizmoSpace.lg;
        // Tiles of one width that fill the line: two on a phone.
        final columns = ((inner + gap) / (200 + gap)).floor().clamp(2, 12);
        final width = (inner - gap * (columns - 1)) / columns;
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(QuizmoSpace.lg),
              sliver: SliverList.list(
                children: [
                  if (local.isEmpty && remote.isEmpty) ...[
                    if (!loadingServer)
                      EmptyHint(
                        context.tr(
                          'Noch keine Meme-Sets auf diesem Gerät. Importiere welche oder nimm ein eigenes Bild.',
                        ),
                        icon: Icons.mood,
                      ),
                    Wrap(
                      spacing: QuizmoSpace.sm,
                      runSpacing: QuizmoSpace.sm,
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('meme-creator-import'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 44),
                          ),
                          onPressed: _import,
                          icon: const Icon(Icons.file_open_outlined),
                          label: Text(
                            context.tr('Meme-Sets importieren (ZIP)'),
                          ),
                        ),
                        own,
                      ],
                    ),
                  ] else ...[
                    Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: inner < 720 ? inner : 320,
                          child: _search(),
                        ),
                        SizedBox(
                          width: inner < 720 ? inner : 280,
                          child: _setChoice(local, remote, chosen),
                        ),
                        own,
                      ],
                    ),
                    const SizedBox(height: gap),
                    Text(
                      shown.length == templates.length
                          ? context.tr('{0} Vorlagen', [templates.length])
                          : context.tr('{0} von {1} Vorlagen', [
                              shown.length,
                              templates.length,
                            ]),
                      style: quiet,
                    ),
                    if (shown.isEmpty)
                      EmptyHint(
                        query.trim().isEmpty
                            ? context.tr('Hier sind noch keine Vorlagen.')
                            : context.tr('Keine Vorlage passt zu „{0}“.', [
                                query.trim(),
                              ]),
                        icon: Icons.search_off,
                      ),
                  ],
                  if (loadingServer) ...[
                    const SizedBox(height: gap),
                    Text(
                      context.tr('Vorlagen vom Server werden geladen …'),
                      style: quiet,
                    ),
                  ] else if (serverFailed)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        key: const ValueKey('meme-creator-retry'),
                        onPressed: _load,
                        icon: const Icon(Icons.refresh),
                        label: Text(
                          context.tr(
                            'Nicht alle Sets vom Server geladen. Erneut versuchen',
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                QuizmoSpace.lg,
                0,
                QuizmoSpace.lg,
                QuizmoSpace.xxl,
              ),
              // Only the tiles on screen are built (and, from the server,
              // loaded).
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: gap,
                  crossAxisSpacing: gap,
                  mainAxisExtent:
                      width * 3 / 4 +
                      MediaQuery.textScalerOf(context).scale(24) +
                      2 * QuizmoSpace.sm,
                ),
                itemCount: shown.length,
                itemBuilder: (context, index) => _TemplateTile(
                  key: ValueKey('meme-creator-tile-${shown[index].id}'),
                  image: shown[index],
                  onTap: () => _open(shown[index]),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _search() => TextField(
    key: const ValueKey('meme-creator-search'),
    controller: search,
    textInputAction: TextInputAction.search,
    decoration: InputDecoration(
      prefixIcon: const Icon(Icons.search),
      hintText: context.tr('Vorlagen durchsuchen'),
      suffixIcon: query.isEmpty
          ? null
          : IconButton(
              tooltip: context.tr('Suche löschen'),
              icon: const Icon(Icons.close),
              onPressed: () {
                search.clear();
                setState(() => query = '');
              },
            ),
    ),
    onChanged: (value) => setState(() => query = value),
  );

  Widget _setChoice(
    List<MemeSet> local,
    List<MemeServerSet> remote,
    String? chosen,
  ) => DropdownButtonFormField<String>(
    // The field keeps its first value: a set that is gone starts it anew.
    key: ValueKey('meme-creator-set-$chosen'),
    initialValue: chosen ?? '',
    isExpanded: true,
    decoration: InputDecoration(labelText: context.tr('Meme-Set')),
    items: [
      DropdownMenuItem(value: '', child: Text(context.tr('Alle Sets'))),
      for (final set in local)
        DropdownMenuItem(
          value: set.id,
          child: Text(set.name, overflow: TextOverflow.ellipsis),
        ),
      for (final set in remote)
        DropdownMenuItem(
          value: set.id,
          child: Row(
            children: [
              Expanded(child: Text(set.name, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: QuizmoSpace.sm),
              Icon(
                Icons.cloud_outlined,
                size: 18,
                semanticLabel: context.tr('Auf dem Server'),
              ),
            ],
          ),
        ),
    ],
    onChanged: (value) =>
        setState(() => setId = (value ?? '').isEmpty ? null : value),
  );
}

/// A template to choose: the still picture and its name.
class _TemplateTile extends StatelessWidget {
  const _TemplateTile({required this.image, required this.onTap, super.key});

  final MemeImage image;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ColoredBox(
                color: theme.colorScheme.surfaceContainerHighest,
                child: ExcludeSemantics(child: _still(context)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(QuizmoSpace.sm),
              child: Text(
                image.name.isEmpty ? context.tr('Vorlage') : image.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _still(BuildContext context) {
    final quiet = Theme.of(context).colorScheme.onSurfaceVariant;
    if (image.asset.hasData) {
      return MemeStill(image: image, fit: BoxFit.contain);
    }
    final poster = image.poster;
    // A video of the server: its poster says enough, the film is loaded when
    // somebody picks it.
    if (image.isVideo && poster == null) {
      return Center(child: Icon(Icons.movie_outlined, color: quiet));
    }
    final shown = image.isVideo ? MemeImage(asset: poster!) : image;
    return MemeServerPictures(
      enabled: true,
      child: MemePictureBytes(
        imageId: shown.id,
        template: shown,
        builder: (context, loaded, status, _) =>
            loaded == null || !loaded.asset.hasData
            ? Center(
                child: Icon(
                  status == MemePictureStatus.loading
                      ? Icons.cloud_download_outlined
                      : Icons.image_not_supported_outlined,
                  color: quiet,
                ),
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  MemeStill(image: loaded, fit: BoxFit.contain),
                  if (image.isVideo)
                    Align(
                      alignment: Alignment.bottomRight,
                      child: Padding(
                        padding: const EdgeInsets.all(QuizmoSpace.xs),
                        child: Icon(Icons.play_circle_outline, color: quiet),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
