/// What a player sees in a Meme-Party (#116): readiness and import in the
/// lobby, the caption editor with extra texts and rerolls, the rating with
/// Meme Buddy, the results. Loaded deferred by the player page.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/data/quiz_awards.dart';
import '../../core/models/models.dart';
import '../../core/net/meme_lan_store.dart';
import '../../core/net/room_keys.dart';
import '../../core/protocol/messages.dart';
import '../common/awards_view.dart';
import '../common/near_screen.dart';
import '../common/quizmo_theme.dart';
import '../common/scoreboard_view.dart';
import '../common/stage_beside.dart';
import '../l10n/app_localizations.dart';
import '../player/player_session_cubit.dart';
import '../player/player_stage.dart';
import '../settings/experimental_settings.dart';
import 'meme_box_controls.dart';
import 'meme_cropper.dart';
import 'meme_download_links.dart';
import 'meme_host.dart';
import 'meme_host_download.dart';
import 'meme_library_access.dart';
import 'meme_library_ui.dart';
import 'meme_look.dart';
import 'meme_picture_disk.dart';
import 'meme_render.dart';
import 'meme_server_access.dart';
import 'meme_tv_stage.dart';
import 'meme_view.dart';

part 'meme_player_finale.dart';
part 'meme_player_guess.dart';

/// The Meme-Party view of the joined player in [state].
class MemePlayerView extends StatefulWidget {
  /// Creates the view.
  const MemePlayerView({
    required this.state,
    this.staged = false,
    this.footer,
    super.key,
  });

  final PlayerSessionState state;

  /// Whether the page shows the TV view beside the controls (a player at a
  /// computer); [footer] then stands below the controls.
  final bool staged;
  final Widget? footer;

  @override
  State<MemePlayerView> createState() => _MemePlayerViewState();
}

class _MemePlayerViewState extends State<MemePlayerView> {
  String? _reported;

  /// Keeps the caption being written when the page changes its layout.
  final _phaseKey = GlobalKey(debugLabel: 'meme-phase');

  MemeState get meme => widget.state.game!.meme!;

  /// The LAN host's pictures while it streams them (experimental, #211).
  LanMemeStore? _lanStore;
  MemeServerAccess? _lan;
  String _prefetched = '';
  Timer? _statsTimer;
  late final PlayerSessionCubit _session = context.read<PlayerSessionCubit>();

  @override
  void initState() {
    super.initState();
    MemeLibraryAccess.instance.loadForParty().ignore();
    _syncLan();
  }

  @override
  void didUpdateWidget(MemePlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncLan();
  }

  @override
  void dispose() {
    // A rebuild of the page also disposes this view: the cache is emptied
    // only when the device left the party (or the lobby moved on).
    final game = _session.state.game;
    _closeLan(partyOver: game?.meme == null || !game!.meme!.streamed);
    super.dispose();
  }

  /// Opens the picture source when the host streams, closes it when it
  /// stops, and loads ahead what the host names ([MemeState.prefetch]).
  void _syncLan() {
    final cubit = _session;
    final host = cubit.hostUri;
    if (!meme.streamed || host == null) {
      _closeLan(partyOver: false);
      return;
    }
    if (_lanStore == null) {
      final store = LanMemeStore(
        host,
        credential: () => cubit.playerCredential,
        // An encrypted room (#228): from the server, opened on this device.
        grants: RoomKeys.of(host) == null ? null : cubit.blockGrants,
        disk: MemePictureCacheSettings.instance.value.value
            ? _OpeningDisk(createMemePictureDisk(), host.toString())
            : null,
      );
      _lanStore = store;
      _lan = MemeServerAccess(store);
      MemeServerAccess.lanParty = _lan;
      unawaited(MemePictureCacheSettings.instance.load());
      _statsTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => publishMemeStats(jsonEncode(store.stats.toJson())),
      );
    }
    _prefetch();
  }

  void _prefetch() {
    final lan = _lan;
    if (lan == null) return;
    final ids = [
      for (final id in meme.prefetch)
        if (!MemeLibraryAccess.instance.has(id)) id,
    ];
    final key = ids.join(',');
    if (key == _prefetched) return;
    _prefetched = key;
    final templates = meme.templates;
    unawaited(() async {
      for (final id in ids) {
        if (!identical(_lan, lan)) return;
        try {
          await lan.loadPicture(id, template: templates[id]);
        } on Object {
          // The view tries again when the picture comes up.
        }
      }
    }());
  }

  void _closeLan({required bool partyOver}) {
    final store = _lanStore;
    if (store == null) return;
    _statsTimer?.cancel();
    _statsTimer = null;
    publishMemeStats(jsonEncode(store.stats.toJson()));
    if (identical(MemeServerAccess.lanParty, _lan)) {
      MemeServerAccess.lanParty = null;
    }
    _lanStore = null;
    _lan = null;
    _prefetched = '';
    unawaited(store.close(clearDisk: partyOver));
  }

  /// Tells the host which sets this device holds whenever that changes.
  void _report(MemeLibrary library) {
    final available = [
      for (final ref in meme.sets)
        if (library.sets[ref.id] case final set?)
          set.ref
        // The host's own device in the preview.
        else if (MemeServerAccess.instance.holds(ref))
          ref,
    ];
    final key = [
      widget.state.playerId,
      for (final ref in available) '${ref.id}:${ref.versionId}',
    ].join('|');
    if (key == _reported) return;
    _reported = key;
    scheduleMicrotask(
      () => context.read<PlayerSessionCubit>().meme(MemeSetsAction(available)),
    );
  }

  @override
  Widget build(BuildContext context) => MemeLook(
    style: meme.style,
    design: widget.state.game!.design,
    // Without the sets, pictures are loaded by id when the state shows them.
    child: MemeServerPictures.forParty(
      meme,
      lan: _lan,
      child: MemeBackdrop(child: _view()),
    ),
  );

  Widget _view() => ValueListenableBuilder<MemeLibrary?>(
    valueListenable: MemeLibraryAccess.instance.party,
    builder: (context, library, _) {
      if (library != null) _report(library);
      // While the host sends the pictures (#211, #228) nothing is missing.
      final missing = [
        if (!meme.streamed)
          for (final ref in library?.missing(meme.sets) ?? <MemeSetRef>[])
            if (!MemeServerAccess.instance.holds(ref)) ref,
      ];
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final finished = meme.phase == MemePhase.finished;
      final content = KeyedSubtree(
        key: _phaseKey,
        child: missing.isNotEmpty
            ? _MissingSets(missing: missing, links: memeLinksFor(meme, missing))
            : _phase(),
      );
      if (widget.staged) {
        return StageBeside(child: _staged(content, ready: missing.isEmpty));
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          // One readable column in the middle of a wide window.
          final side = math.max(
            QuizmoSpace.lg,
            (constraints.maxWidth - _maxColumnWidth) / 2,
          );
          return ListView(
            // Every phase starts at its top: whoever scrolled down to vote
            // sees the winner, not the middle of the result.
            key: ValueKey(meme.phase),
            padding: EdgeInsets.fromLTRB(
              side,
              QuizmoSpace.lg,
              side,
              QuizmoSpace.xl,
            ),
            children: [
              if (meme.round > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: QuizmoSpace.xs),
                  child: MemeOverline(
                    meme.inFinale
                        ? context.tr('Finale')
                        : context.tr('Runde {0} von {1}', [
                            meme.round,
                            meme.rounds,
                          ]),
                    color: scheme.primary,
                  ),
                ),
              Text(
                memePhaseText(context, meme),
                // The end of the party is the one bigger title.
                style: finished
                    ? theme.textTheme.headlineMedium
                    : theme.textTheme.titleLarge,
              ),
              const SizedBox(height: QuizmoSpace.lg),
              content,
            ],
          );
        },
      );
    },
  );

  Widget _phase() {
    // The winner is celebrated once: on the stage where there is one.
    final celebrate = !widget.staged;
    return switch (meme.phase) {
      MemePhase.lobby => _Notice(
        icon: Icons.check_circle,
        tone: _NoticeTone.success,
        text: context.tr('Bereit! Warte, bis die Spielleitung startet.'),
      ),
      MemePhase.writing => _Writing(
        key: ValueKey(
          'meme-writing-${meme.round}-${meme.assignments[widget.state.playerId]}',
        ),
        state: widget.state,
        footer: widget.footer,
      ),
      MemePhase.voting => _Voting(state: widget.state),
      MemePhase.roundResult => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _GuessSummary(results: meme.results, playerId: widget.state.playerId),
          MemeResultsList(
            results: meme.results,
            game: widget.state.game!,
            celebrate: celebrate,
          ),
        ],
      ),
      MemePhase.finaleShow => _FinaleShow(state: widget.state),
      MemePhase.finaleVote => _FinaleVote(state: widget.state),
      MemePhase.finaleResult => MemeFinaleResults(
        game: widget.state.game!,
        celebrate: celebrate,
      ),
      MemePhase.finished => _Finished(state: widget.state),
    };
  }

  /// The page at a computer: the TV view beside [content]. Whoever writes a
  /// caption gets the large side for the own picture instead.
  Widget _staged(Widget content, {required bool ready}) {
    final playerId = widget.state.playerId;
    final own = meme.templates[meme.assignments[playerId]];
    if (ready && meme.phase == MemePhase.writing && own != null) return content;
    return StagedLayout(
      footer: widget.footer,
      stage: TvMemePictures.shared(
        access: _lan,
        child: PlayerStage(state: widget.state),
      ),
      controls: ListView(
        // Every phase starts at its top, see below.
        key: ValueKey(meme.phase),
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        children: switch (meme.phase) {
          // The memes to save and look at are a long list.
          MemePhase.roundResult || MemePhase.finaleResult => [
            StageStandings(state: widget.state),
            const SizedBox(height: QuizmoSpace.lg),
            content,
          ],
          // The end has the standings itself.
          MemePhase.finished => [content],
          MemePhase.lobby ||
          MemePhase.writing ||
          MemePhase.voting ||
          MemePhase.finaleShow ||
          MemePhase.finaleVote => [
            content,
            StageStandings(state: widget.state),
          ],
        },
      ),
    );
  }

  /// Widest the column gets; a meme is a picture, so a little more than a
  /// question without media.
  static const double _maxColumnWidth = 640;
}

/// Where the meme stands on the page: in the middle, in its own format, and
/// never so tall that the controls below a portrait template leave the
/// screen.
class _Stage extends StatelessWidget {
  const _Stage({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: math.max(240, MediaQuery.sizeOf(context).height * 0.55),
    ),
    child: Center(heightFactor: 1, child: child),
  );
}

enum _NoticeTone { success, stage, quiet }

/// A line that tells the player where they stand: an icon and a sentence on
/// a quiet card.
class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.text,
    required this.tone,
    this.textKey,
  });

  final IconData icon;
  final String text;
  final _NoticeTone tone;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    // One quiet surface for every tone: the icon carries the colour.
    final mark = switch (tone) {
      _NoticeTone.success => colors.success,
      _NoticeTone.stage => scheme.primary,
      _NoticeTone.quiet => scheme.onSurfaceVariant,
    };
    return Card(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: QuizmoSpace.lg,
          vertical: QuizmoSpace.md,
        ),
        child: Row(
          children: [
            ExcludeSemantics(child: Icon(icon, size: 22, color: mark)),
            const SizedBox(width: QuizmoSpace.md),
            Expanded(
              child: Text(
                text,
                key: textKey,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: scheme.onSurface,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MissingSets extends StatelessWidget {
  const _MissingSets({required this.missing, required this.links});
  final List<MemeSetRef> missing;

  /// Where the host says the sets can be downloaded (#161).
  final List<({String? setName, Uri uri})> links;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      key: const ValueKey('meme-missing-sets'),
      // From the scheme: readable under any quiz design.
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                ExcludeSemantics(
                  child: Icon(
                    Icons.folder_off_outlined,
                    color: QuizmoColors.of(context).warning,
                  ),
                ),
                const SizedBox(width: QuizmoSpace.sm),
                Expanded(
                  child: Text(
                    context.tr('Dir fehlen Meme-Sets'),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: QuizmoSpace.sm),
            Text(
              context.tr(
                'Die Party spielt mit diesen Meme-Sets. Hol sie auf dein Gerät, dann bist du bereit: {0}',
                [missing.map((ref) => ref.name).join(', ')],
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            // Straight from the host in the LAN (#209).
            MemeHostDownload(missing: missing),
            for (final (:setName, :uri) in links) ...[
              const SizedBox(height: QuizmoSpace.lg),
              MemeDownloadLinkRow(uri: uri, setName: setName),
            ],
            const SizedBox(height: QuizmoSpace.lg),
            OutlinedButton.icon(
              key: const ValueKey('meme-player-import'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: () async {
                await importMemeFiles(context, quizzes: const []);
                await MemeLibraryAccess.instance.release();
              },
              icon: const Icon(Icons.file_open_outlined),
              label: Text(context.tr('Meme-Sets importieren (ZIP)')),
            ),
          ],
        ),
      ),
    );
  }
}

class _Writing extends StatefulWidget {
  const _Writing({required this.state, this.footer, super.key});
  final PlayerSessionState state;

  /// Below the fields when the picture stands beside them.
  final Widget? footer;
  @override
  State<_Writing> createState() => _WritingState();
}

/// The caption in progress, kept outside the view: a rebuilt view (a new
/// connection, another screen in between) continues with the texts and the
/// own extra text boxes of the same round and template.
({
  String key,
  List<String> texts,
  List<MemeExtraText> extras,
  Set<int> removed,
  MemeCrop? crop,
})?
_keptCaption;

class _WritingState extends State<_Writing> {
  late final List<TextEditingController> texts;
  final extras = <(MemeTextBox, TextEditingController)>[];
  int? selectedExtra;
  Timer? _draft;

  /// Boxes of the template the player removed from the own meme (#140).
  final removed = <int>{};

  /// The part of the picture the own meme shows (#214), `null`: as the
  /// template.
  MemeCrop? crop;

  /// The frame while the player crops.
  MemeCrop? _cropping;

  /// The player proposes the own crop and extra boxes for the template.
  bool _suggest = false;

  MemeState get meme => widget.state.game!.meme!;
  String? get imageId => meme.assignments[widget.state.playerId];
  MemeImage? get template => imageId == null ? null : meme.templates[imageId];

  String get _captionKey => '${widget.state.playerId}|${meme.round}|$imageId';

  @override
  void initState() {
    super.initState();
    final kept = _keptCaption?.key == _captionKey ? _keptCaption : null;
    texts = [
      for (final (index, _)
          in (template?.effectiveBoxes ?? const <MemeTextBox>[]).indexed)
        TextEditingController(
          text: kept != null && index < kept.texts.length
              ? kept.texts[index]
              : '',
        )..addListener(_changed),
    ];
    removed.addAll(kept?.removed ?? const {});
    crop = kept?.crop;
    for (final extra in kept?.extras ?? const <MemeExtraText>[]) {
      extras.add((
        extra.box,
        TextEditingController(text: extra.text)..addListener(_changed),
      ));
    }
  }

  void _keep() => _keptCaption = (
    key: _captionKey,
    texts: [for (final controller in texts) controller.text],
    extras: [
      for (final (box, controller) in extras)
        MemeExtraText(box: box, text: controller.text),
    ],
    removed: {...removed},
    crop: crop,
  );

  @override
  void dispose() {
    _draft?.cancel();
    for (final controller in [...texts, for (final (_, c) in extras) c]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _changed() {
    _keep();
    setState(() {});
    _draft?.cancel();
    _draft = Timer(const Duration(milliseconds: 400), () => _send(done: false));
  }

  MemeEntry _entry() => MemeEntry(
    imageId: imageId!,
    texts: [for (final controller in texts) controller.text],
    extras: [
      for (final (box, controller) in extras)
        if (controller.text.trim().isNotEmpty)
          MemeExtraText(box: box, text: controller.text),
    ],
    removedBoxes: {...removed},
    crop: crop,
  );

  /// Takes the frame: the own texts keep their place on the picture.
  void _takeCrop() {
    final next = _cropping!;
    final from = crop ?? template!.crop;
    setState(() {
      _cropping = null;
      final moved = remapMemeBoxes(
        [for (final (box, _) in extras) box],
        from: from,
        to: next,
      );
      for (final (index, box) in moved.indexed) {
        extras[index] = (box, extras[index].$2);
      }
      // As the template again: nothing of its own to hand in.
      crop = next == (template!.crop ?? MemeCrop.full) ? null : next;
    });
    _changed();
  }

  void _send({required bool done}) {
    if (imageId == null || !mounted) return;
    final entry = _entry();
    context.read<PlayerSessionCubit>().meme(
      MemeSubmitAction(
        entry: entry,
        done: done,
        suggestBoxes: done && _suggest && _ownLayout(entry),
      ),
    );
  }

  /// Whether [entry] differs from the template in crop or boxes.
  static bool _ownLayout(MemeEntry entry) =>
      entry.extras.isNotEmpty ||
      entry.removedBoxes.isNotEmpty ||
      entry.crop != null;

  void _addExtra() {
    setState(() {
      extras.add((
        const MemeTextBox(
          left: 0.3,
          top: 0.4,
          right: 0.7,
          bottom: 0.55,
          whiteBackground: true,
          style: MemeTextStyle.plainDark,
        ),
        TextEditingController()..addListener(_changed),
      ));
      selectedExtra = extras.length - 1;
    });
    _keep();
  }

  void _setExtra(int index, MemeTextBox box) {
    setState(() => extras[index] = (box, extras[index].$2));
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    final playerId = widget.state.playerId;
    final template = this.template;
    if (playerId == null || template == null) {
      return _Notice(
        icon: Icons.event_seat_outlined,
        tone: _NoticeTone.quiet,
        text: context.tr('Du spielst diese Runde nicht mit.'),
      );
    }
    final handedIn = meme.entries[playerId]?.imageId == template.id;
    // A host may lower the limit below what was used (#160): none left.
    final rerollsLeft = math.max(
      0,
      meme.rerolls - (meme.rerollsUsed[playerId] ?? 0),
    );
    final entry = _entry();
    final layout = memeEntryLayout(entry, template);
    final boxes = layout.boxes;
    final cropping = handedIn ? null : _cropping;
    if (cropping != null) {
      void change(MemeCrop next) => setState(() => _cropping = next);
      return _page(
        picture: MemeCropPicture(
          template: template,
          crop: cropping,
          onChanged: change,
        ),
        controls: [
          const SizedBox(height: QuizmoSpace.md),
          MemeCropControls(
            crop: cropping,
            onChanged: change,
            onDone: _takeCrop,
            onCancel: () => setState(() => _cropping = null),
          ),
        ],
      );
    }
    return _page(
      // The reroll stands above the template (#145): next to the picture,
      // far from "Meme abgeben", and it never covers a part of it.
      reroll: !handedIn && meme.rerolls > 0
          ? _RerollButton(rerollsLeft: rerollsLeft)
          : null,
      bonus: !handedIn && meme.playsRerollBonus && meme.rerolls > 0
          ? _RerollBonusHint(points: meme.rerollBonusOf(playerId))
          : null,
      // A new template (the first one, a reroll) arrives in the style of
      // the party.
      picture: MemeEntrance(
        trigger: template.id,
        child: MemeFrame(
          seed: meme.round,
          child: MemeView(
            key: const ValueKey('meme-editor-preview'),
            imageId: template.id,
            // What the game knows about the picture (type, poster), for
            // a template that is loaded from the server.
            template: template,
            boxes: boxes,
            crop: layout.crop,
            texts: entry.texts,
            removedBoxes: removed,
            extras: [
              for (final (box, controller) in extras)
                // An empty own text is not handed in.
                if (!handedIn || controller.text.trim().isNotEmpty)
                  MemeExtraText(box: box, text: controller.text),
            ],
            // A meme that is handed in shows what the others will see.
            showHints: !handedIn,
            overlay: handedIn
                ? null
                : (context, size) => MemeBoxesOverlay(
                    size: size,
                    boxes: [for (final (box, _) in extras) box],
                    selected: selectedExtra,
                    onSelect: (index) => setState(() => selectedExtra = index),
                    onChanged: _setExtra,
                  ),
          ),
        ),
      ),
      controls: [
        const SizedBox(height: QuizmoSpace.md),
        _TemplateVerdict(
          verdict: meme.templateVerdicts[template.id]?[playerId],
          onChanged: (verdict) => context.read<PlayerSessionCubit>().meme(
            MemeTemplateVerdictAction(imageId: template.id, verdict: verdict),
          ),
        ),
        const SizedBox(height: QuizmoSpace.md),
        if (handedIn)
          _Notice(
            icon: Icons.check_circle,
            tone: _NoticeTone.success,
            text: context.tr('Abgegeben. Warte auf die anderen.'),
          )
        else ...[
          for (final (index, box) in boxes.indexed)
            if (!removed.contains(index))
              Padding(
                padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
                child: TextField(
                  key: ValueKey('meme-text-$index'),
                  controller: texts[index],
                  maxLength: memeTextMaxLength,
                  decoration: InputDecoration(
                    labelText: box.hint.isEmpty
                        ? context.tr('Text {0}', [index + 1])
                        : box.hint,
                    hintText: box.defaultText.isEmpty ? null : box.defaultText,
                    // The box leaves this meme, default text included (#140).
                    suffixIcon: IconButton(
                      key: ValueKey('meme-remove-box-$index'),
                      tooltip: context.tr('Textfeld entfernen'),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () {
                        setState(() => removed.add(index));
                        _changed();
                      },
                    ),
                  ),
                ),
              ),
          if (removed.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
              child: Wrap(
                spacing: QuizmoSpace.sm,
                runSpacing: QuizmoSpace.xs,
                children: [
                  for (final index in removed.toList()..sort())
                    ActionChip(
                      key: ValueKey('meme-restore-box-$index'),
                      avatar: const Icon(Icons.undo, size: 18),
                      label: Text(
                        context.tr('{0} wiederherstellen', [
                          boxes[index].hint.isEmpty
                              ? context.tr('Text {0}', [index + 1])
                              : boxes[index].hint,
                        ]),
                      ),
                      onPressed: () {
                        setState(() => removed.remove(index));
                        _changed();
                      },
                    ),
                ],
              ),
            ),
          for (final (index, (box, controller)) in extras.indexed)
            _ExtraEditor(
              key: ValueKey('meme-extra-$index'),
              index: index,
              box: box,
              controller: controller,
              selected: index == selectedExtra,
              onSelect: () => setState(() => selectedExtra = index),
              onChanged: (next) => _setExtra(index, next),
              onRemove: () {
                setState(() {
                  extras.removeAt(index).$2.dispose();
                  selectedExtra = null;
                });
                _changed();
              },
            ),
          Wrap(
            spacing: QuizmoSpace.sm,
            runSpacing: QuizmoSpace.sm,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('meme-crop'),
                onPressed: () =>
                    setState(() => _cropping = layout.crop ?? MemeCrop.full),
                icon: const Icon(Icons.crop),
                label: Text(context.tr('Bild zuschneiden')),
              ),
              if (extras.length < meme.extraTexts)
                OutlinedButton.icon(
                  key: const ValueKey('meme-add-extra'),
                  onPressed: _addExtra,
                  icon: const Icon(Icons.add_comment_outlined),
                  label: Text(context.tr('Eigenen Text hinzufügen')),
                ),
            ],
          ),
          if (_ownLayout(entry))
            CheckboxListTile(
              key: const ValueKey('meme-suggest-boxes'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _suggest,
              onChanged: (value) => setState(() => _suggest = value ?? false),
              title: Text(
                context.tr(
                  entry.crop == null
                      ? 'Meine Textfelder für diese Vorlage vorschlagen'
                      : 'Meinen Zuschnitt mit Textfeldern für diese Vorlage vorschlagen',
                ),
              ),
              subtitle: Text(
                context.tr(
                  entry.crop == null
                      ? 'Die Spielleitung sieht die Felder (ohne deine Texte) und kann sie für alle übernehmen.'
                      : 'Die Spielleitung sieht Zuschnitt und Felder (ohne deine Texte) und kann sie für alle übernehmen.',
                ),
              ),
            ),
          const SizedBox(height: QuizmoSpace.lg),
          // The one main action, as wide as the thumb reaches.
          FilledButton.icon(
            key: const ValueKey('meme-submit'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
            ),
            onPressed: () {
              _draft?.cancel();
              _send(done: true);
            },
            icon: const Icon(Icons.send),
            label: Text(context.tr('Meme abgeben')),
          ),
        ],
      ],
    );
  }

  /// The picture above its [controls], or large beside them at a computer.
  Widget _page({
    required Widget picture,
    required List<Widget> controls,
    Widget? reroll,
    Widget? bonus,
  }) {
    // The hint gets a line of its own: beside the button there is no room for
    // it on a phone, least of all with large text.
    final button = reroll == null
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (bonus != null) ...[
                bonus,
                const SizedBox(height: QuizmoSpace.xs),
              ],
              reroll,
            ],
          );
    if (!StageBeside.of(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Deadline(meme: meme),
          if (button != null) ...[
            button,
            // Room for the tape of the frame, which reaches above the picture.
            const SizedBox(height: QuizmoSpace.md),
          ],
          _Stage(child: picture),
          ...controls,
        ],
      );
    }
    final theme = Theme.of(context);
    return StagedLayout(
      footer: widget.footer,
      stage: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        child: Card(
          margin: EdgeInsets.zero,
          color: theme.colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(QuizmoSpace.xl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          MemeOverline(
                            context.tr('Runde {0} von {1}', [
                              meme.round,
                              meme.rounds,
                            ]),
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(height: QuizmoSpace.xs),
                          Text(
                            memePhaseText(context, meme),
                            style: theme.textTheme.titleLarge,
                          ),
                        ],
                      ),
                    ),
                    if (bonus != null) ...[
                      const SizedBox(width: QuizmoSpace.lg),
                      Flexible(child: bonus),
                      const SizedBox(width: QuizmoSpace.lg),
                    ],
                    ?reroll,
                  ],
                ),
                const SizedBox(height: QuizmoSpace.lg),
                _Deadline(meme: meme),
                Expanded(child: Center(child: picture)),
              ],
            ),
          ),
        ),
      ),
      controls: ListView(
        padding: const EdgeInsets.fromLTRB(
          QuizmoSpace.lg,
          QuizmoSpace.sm,
          QuizmoSpace.lg,
          QuizmoSpace.lg,
        ),
        children: [
          ...controls,
          StageStandings(state: widget.state),
        ],
      ),
    );
  }
}

/// "Neu ziehen" above the template (#145), stating how many rerolls are
/// left.
class _RerollButton extends StatelessWidget {
  const _RerollButton({required this.rerollsLeft});

  final int rerollsLeft;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FilledButton.tonalIcon(
      key: const ValueKey('meme-reroll'),
      style: FilledButton.styleFrom(
        backgroundColor: scheme.surfaceContainerHighest,
        foregroundColor: scheme.onSurface,
        visualDensity: VisualDensity.compact,
        // The theme stretches buttons to the full width; this one is only as
        // wide as its label.
        minimumSize: const Size(0, 40),
      ),
      onPressed: rerollsLeft > 0
          ? () => context.read<PlayerSessionCubit>().meme(
              const MemeRerollAction(),
            )
          : null,
      icon: const Icon(Icons.casino_outlined),
      label: Text(context.tr('Neu ziehen ({0})', [rerollsLeft])),
    );
  }
}

/// What staying with this template is worth, next to the button that gives it
/// away.
class _RerollBonusHint extends StatelessWidget {
  const _RerollBonusHint({required this.points});

  /// The bonus still to get, 0 when it is gone for this round.
  final int points;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final left = points > 0;
    final color = left
        ? theme.colorScheme.onSurface
        : theme.colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Icon(
            left ? Icons.redeem_outlined : Icons.info_outline,
            size: 20,
            color: left ? theme.colorScheme.primary : color,
          ),
        ),
        const SizedBox(width: QuizmoSpace.sm),
        Flexible(
          child: Text(
            left
                ? context.tr(
                    '+{0} Bonus fürs Behalten, wenn dein Meme gefällt',
                    [points],
                  )
                : context.tr('Kein Bonus mehr in dieser Runde'),
            key: const ValueKey('meme-reroll-bonus-hint'),
            style: theme.textTheme.bodyMedium?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

/// "How do you like this template?": good or bad, tapped again to take it
/// back. Helps the host to sort out templates.
class _TemplateVerdict extends StatelessWidget {
  const _TemplateVerdict({required this.verdict, required this.onChanged});

  final MemeTemplateVerdict? verdict;
  final ValueChanged<MemeTemplateVerdict?> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: QuizmoSpace.sm,
      runSpacing: QuizmoSpace.xs,
      children: [
        Text(
          context.tr('Die Vorlage ist'),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        for (final (value, icon, label) in [
          (MemeTemplateVerdict.good, Icons.thumb_up_alt_outlined, 'gut'),
          (MemeTemplateVerdict.bad, Icons.thumb_down_alt_outlined, 'schlecht'),
        ])
          ChoiceChip(
            key: ValueKey('meme-template-${value.name}'),
            selected: verdict == value,
            avatar: verdict == value ? null : Icon(icon, size: 18),
            label: Text(context.tr(label)),
            onSelected: (_) => onChanged(verdict == value ? null : value),
          ),
      ],
    );
  }
}

class _ExtraEditor extends StatelessWidget {
  const _ExtraEditor({
    required this.index,
    required this.box,
    required this.controller,
    required this.selected,
    required this.onSelect,
    required this.onChanged,
    required this.onRemove,
    super.key,
  });

  final int index;
  final MemeTextBox box;
  final TextEditingController controller;
  final bool selected;
  final VoidCallback onSelect;
  final ValueChanged<MemeTextBox> onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shape = switch (theme.cardTheme.shape) {
      final RoundedRectangleBorder shape => shape,
      _ => RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: QuizmoSpace.md),
      child: Card(
        // From the scheme: readable under any quiz design.
        color: scheme.surfaceContainerLow,
        // The box that is selected on the picture has the thick edge here
        // as well.
        shape: selected
            ? shape.copyWith(side: BorderSide(color: scheme.primary, width: 2))
            : null,
        child: Padding(
          padding: const EdgeInsets.all(QuizmoSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: controller,
                onTap: onSelect,
                maxLength: memeTextMaxLength,
                decoration: InputDecoration(
                  labelText: context.tr('Eigener Text {0}', [index + 1]),
                ),
              ),
              MemeStyleChips(box: box, onChanged: onChanged),
              const SizedBox(height: QuizmoSpace.sm),
              MemeFontChips(
                selected: box.font,
                onSelected: (font) => onChanged(box.copyWith(font: font)),
              ),
              const SizedBox(height: QuizmoSpace.sm),
              Wrap(
                spacing: QuizmoSpace.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    label: Text(context.tr('Weißer Hintergrund')),
                    selected: box.whiteBackground,
                    onSelected: (value) => onChanged(
                      box.copyWith(
                        whiteBackground: value,
                        style: value
                            ? MemeTextStyle.plainDark
                            : MemeTextStyle.outline,
                      ),
                    ),
                  ),
                  ...memeBoxMoveButtons(
                    context,
                    index: index,
                    box: box,
                    onChanged: onChanged,
                  ),
                  IconButton(
                    tooltip: context.tr('Eigenen Text löschen'),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: onRemove,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The clock of the phase: a line that runs out and the time at its end.
/// Nothing without a time limit.
class _Deadline extends StatelessWidget {
  const _Deadline({required this.meme});
  final MemeState meme;
  @override
  Widget build(BuildContext context) {
    final deadline = meme.deadlineMicros;
    if (deadline == null) return const SizedBox.shrink();
    final cubit = context.read<PlayerSessionCubit>();
    final total = memePhaseSeconds(meme);
    return MemeSecondsLeft(
      deadlineMicros: deadline,
      now: cubit.hostNowMicros,
      builder: (context, seconds) => Padding(
        padding: const EdgeInsets.only(bottom: QuizmoSpace.lg),
        child: MemeClock(seconds: seconds, total: total),
      ),
    );
  }
}

class _Voting extends StatefulWidget {
  const _Voting({required this.state});
  final PlayerSessionState state;

  @override
  State<_Voting> createState() => _VotingState();
}

/// Every rating and guess shows at once (#137): the tapped choice is marked
/// before the host confirms it, and one that came too late says so instead of
/// vanishing with the meme.
class _VotingState extends State<_Voting> {
  /// The rating and the guess sent for the meme at [_pendingIndex], until
  /// confirmed.
  MemeVote? _pending;
  String? _pendingGuess;
  int? _pendingIndex;

  @override
  void didUpdateWidget(_Voting old) {
    super.didUpdateWidget(old);
    final meme = widget.state.game?.meme;
    final index = _pendingIndex;
    if (index == null) return;
    final playerId = widget.state.playerId;
    final confirmed = old.state.game?.meme?.votes['$index']?[playerId] != null;
    final moved =
        meme == null ||
        meme.phase != MemePhase.voting ||
        meme.votingIndex != index;
    if (!moved) {
      if (meme.votes['$index']?[playerId] != null) _pending = null;
      if (meme.guesses['$index']?[playerId] == _pendingGuess) {
        _pendingGuess = null;
      }
      return;
    }
    final ratedTooLate = !confirmed && _pending != null;
    if (ratedTooLate || _pendingGuess != null) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final text = context.tr(
        ratedTooLate
            ? 'Deine Bewertung kam zu spät und zählt nicht mehr.'
            : 'Dein Tipp kam zu spät und zählt nicht mehr.',
      );
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => messenger?.showSnackBar(SnackBar(content: Text(text))),
      );
    }
    _pending = null;
    _pendingGuess = null;
    _pendingIndex = null;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final meme = state.game!.meme!;
    final entry = meme.currentEntry;
    final playerId = state.playerId;
    if (entry == null || playerId == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    final slot = '${meme.votingIndex}';
    final confirmed = meme.votes[slot]?[playerId];
    final waiting = _pendingIndex == meme.votingIndex ? _pending : null;
    final mine = confirmed ?? waiting;
    final buddy = meme.buddies[playerId];
    final buddyHere = buddy == slot;
    final buddyElsewhere = buddy != null && !buddyHere;
    // "Wer war's?": the others of this round, for whoever plays it.
    final game = state.game!;
    final authors = [
      if (meme.guessesAuthors && meme.assignments.containsKey(playerId))
        for (final id in game.orderedPlayerIds)
          if (id != playerId && meme.assignments.containsKey(id))
            game.players[id]!,
    ];
    final confirmedGuess = meme.guesses[slot]?[playerId];
    final sentGuess = _pendingIndex == meme.votingIndex ? _pendingGuess : null;
    final myGuess = sentGuess ?? confirmedGuess;
    void guess(String author) {
      setState(() {
        _pendingGuess = author;
        _pendingIndex = meme.votingIndex;
      });
      context.read<PlayerSessionCubit>().meme(
        MemeGuessAction(votingIndex: meme.votingIndex, authorId: author),
      );
    }

    final feedback = mine != null && confirmed == null
        ? 'Bewertung wird gesendet …'
        : sentGuess != null
        ? 'Dein Tipp wird gesendet …'
        : confirmed != null && confirmedGuess != null
        ? 'Bewertung und Tipp sind angekommen.'
        : confirmedGuess != null
        ? 'Dein Tipp ist angekommen. Jetzt fehlt noch deine Bewertung.'
        : confirmed == null
        ? null
        : authors.isNotEmpty
        ? 'Deine Bewertung ist angekommen. Jetzt fehlt noch dein Tipp.'
        : 'Deine Bewertung ist angekommen.';
    void rate(MemeVote vote, {bool? giveBuddy}) {
      setState(() {
        _pending = vote;
        _pendingIndex = meme.votingIndex;
      });
      context.read<PlayerSessionCubit>().meme(
        MemeRateAction(
          votingIndex: meme.votingIndex,
          vote: vote,
          buddy: giveBuddy ?? buddyHere,
        ),
      );
    }

    final beside = StageBeside.of(context);
    // Every meme of the vote arrives anew.
    final picture = MemeEntrance(
      trigger: meme.votingIndex,
      child: MemeFrame(
        seed: meme.votingIndex,
        highlight: meme.ownMemeOnStage,
        child: MemeView.entry(entry, meme.templates[entry.imageId]),
      ),
    );
    // Three tiles of the same size: the icon above its word, so no label
    // breaks on a narrow phone.
    final tile = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size.fromHeight(72)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(
          horizontal: QuizmoSpace.xs,
          vertical: QuizmoSpace.sm,
        ),
      ),
      textStyle: WidgetStatePropertyAll(
        theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
    void buddyPressed() => rate(
      buddyHere ? (mine ?? MemeVote.like) : MemeVote.like,
      giveBuddy: !buddyHere,
    );
    final buddyLabel = Text(
      buddyHere
          ? context.tr('Dein Meme Buddy (zählt {0} Likes)', [
              DecimalText(memeBuddyLikes(meme.scoring)),
            ])
          : buddyElsewhere
          ? context.tr('Meme Buddy schon vergeben')
          : context.tr('Zum Meme Buddy machen'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The TV view next to it has the clock and the meme.
        if (!beside) _Deadline(meme: meme),
        if (meme.ownMemeOnStage) ...[
          // The own meme on stage: the style marks it.
          if (!beside) ...[
            _Stage(child: picture),
            const SizedBox(height: QuizmoSpace.lg),
          ],
          _Notice(
            icon: Icons.person_outline,
            tone: _NoticeTone.stage,
            text: context.tr(
              authors.isEmpty ? 'Das ist dein Meme. Du bewertest es nicht.' : 'Das ist dein Meme. Lass dir nichts anmerken: Die anderen raten gerade, von wem es ist.',
            ),
            textKey: const ValueKey('meme-own'),
          ),
        ] else ...[
          if (!beside) ...[
            _Stage(child: picture),
            const SizedBox(height: QuizmoSpace.lg),
          ],
          Row(
            children: [
              for (final (index, (vote, icon, label)) in [
                (MemeVote.like, Icons.thumb_up_alt_outlined, 'Like'),
                (MemeVote.neutral, Icons.sentiment_neutral, 'Neutral'),
                (MemeVote.dislike, Icons.thumb_down_alt_outlined, 'Dislike'),
              ].indexed) ...[
                if (index > 0) const SizedBox(width: QuizmoSpace.sm),
                Expanded(
                  child: Semantics(
                    selected: mine == vote,
                    child: _VoteTile(
                      key: ValueKey('meme-vote-${vote.name}'),
                      selected: mine == vote,
                      style: tile,
                      onPressed: () => rate(vote),
                      icon: mine == vote ? Icons.check : icon,
                      label: context.tr(label),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (authors.isNotEmpty) ...[
            const SizedBox(height: QuizmoSpace.lg),
            _AuthorGuess(players: authors, mine: myGuess, onPick: guess),
          ],
          const SizedBox(height: QuizmoSpace.md),
          Semantics(
            selected: buddyHere,
            child: buddyHere
                // The one Meme Buddy of the round is lit.
                ? FilledButton.icon(
                    key: const ValueKey('meme-buddy'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                      backgroundColor: colors.marquee,
                      foregroundColor: colors.onMarquee,
                    ),
                    onPressed: buddyPressed,
                    icon: const Icon(Icons.star),
                    label: buddyLabel,
                  )
                : OutlinedButton.icon(
                    key: const ValueKey('meme-buddy'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: buddyElsewhere ? null : buddyPressed,
                    icon: const Icon(Icons.star_border),
                    label: buddyLabel,
                  ),
          ),
          if (feedback != null)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.sm),
              child: Text(
                key: const ValueKey('meme-vote-feedback'),
                context.tr(feedback),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          if (meme.votesComplete)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.sm),
              child: _Notice(
                icon: Icons.done_all,
                tone: _NoticeTone.quiet,
                text: meme.deadlineMicros == null
                    ? context.tr(
                        'Bewertung abgeschlossen. Die Spielleitung zeigt gleich das nächste Meme.',
                      )
                    : context.tr(
                        'Bewertung abgeschlossen. Gleich kommt das nächste Meme.',
                      ),
                textKey: const ValueKey('meme-votes-complete'),
              ),
            ),
          if (buddy == null)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.sm),
              child: Text(
                context.tr(
                  // The host may switch the deduction off.
                  meme.scoring.buddyMalusPercent > 0
                      ? 'Vergib in jeder Runde einen Meme Buddy, sonst gibt es Abzug.'
                      : 'Du kannst in dieser Runde noch einen Meme Buddy vergeben.',
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// One rating: filled once it is the player's choice, outlined otherwise.
class _VoteTile extends StatelessWidget {
  const _VoteTile({
    required this.selected,
    required this.style,
    required this.onPressed,
    required this.icon,
    required this.label,
    super.key,
  });

  final bool selected;
  final ButtonStyle style;
  final VoidCallback onPressed;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final child = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 24),
        const SizedBox(height: QuizmoSpace.xs),
        Text(label, maxLines: 1, softWrap: false, overflow: TextOverflow.fade),
      ],
    );
    return selected
        ? FilledButton(style: style, onPressed: onPressed, child: child)
        : OutlinedButton(style: style, onPressed: onPressed, child: child);
  }
}

class _Finished extends StatelessWidget {
  const _Finished({required this.state});
  final PlayerSessionState state;
  @override
  Widget build(BuildContext context) {
    final game = state.game!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ScoreboardView(game: game, highlightPlayerId: state.playerId),
        if (memeAward(game) case final award? when game.showAwards) ...[
          const SizedBox(height: QuizmoSpace.lg),
          AwardsList(awards: [award], ownIds: {?state.playerId}),
        ],
        const SizedBox(height: QuizmoSpace.lg),
        Align(
          alignment: Alignment.centerLeft,
          child: MemeExportAllButton(game: game),
        ),
        const SizedBox(height: QuizmoSpace.xl),
        if (game.meme!.finale?.winners.isNotEmpty ?? false) ...[
          Text(
            context.tr('Finale'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: QuizmoSpace.sm),
          MemeFinaleResults(game: game),
          const SizedBox(height: QuizmoSpace.xl),
        ],
        for (final (index, round) in game.meme!.history.indexed) ...[
          Text(
            context.tr('Runde {0}', [index + 1]),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: QuizmoSpace.sm),
          MemeResultsList(results: round, game: game, round: index + 1),
          const SizedBox(height: QuizmoSpace.xl),
        ],
      ],
    );
  }
}

/// Opens the disk cache for this party once, before the first use; a cache
/// that cannot be opened (private window, blocked storage) is skipped.
final class _OpeningDisk implements MemePictureDisk {
  _OpeningDisk(this._inner, this._party);

  final MemePictureDisk? _inner;
  final String _party;
  late final Future<MemePictureDisk?> _ready = () async {
    final inner = _inner;
    if (inner == null) return null;
    try {
      await inner.open(_party);
      return inner;
    } on Object {
      return null;
    }
  }();

  @override
  Future<void> open(String party) async {}

  @override
  Future<Uint8List?> read(String id) async => (await _ready)?.read(id);

  @override
  Future<void> write(String id, Uint8List bytes) async =>
      (await _ready)?.write(id, bytes);

  @override
  Future<void> clear() async => (await _ready)?.clear();
}
