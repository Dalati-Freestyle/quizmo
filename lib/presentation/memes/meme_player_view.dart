/// What a player sees in a Meme-Party (#116): readiness and import in the
/// lobby, the caption editor with extra texts and rerolls, the rating with
/// Meme Buddy, the results. Loaded deferred by the player page.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/models/models.dart';
import '../../core/protocol/messages.dart';
import '../common/scoreboard_view.dart';
import '../l10n/app_localizations.dart';
import '../player/player_session_cubit.dart';
import 'meme_host.dart';
import 'meme_library_access.dart';
import 'meme_library_ui.dart';
import 'meme_view.dart';

/// The Meme-Party view of the joined player in [state].
class MemePlayerView extends StatefulWidget {
  /// Creates the view.
  const MemePlayerView({required this.state, super.key});

  final PlayerSessionState state;

  @override
  State<MemePlayerView> createState() => _MemePlayerViewState();
}

class _MemePlayerViewState extends State<MemePlayerView> {
  String? _reported;

  MemeState get meme => widget.state.game!.meme!;

  @override
  void initState() {
    super.initState();
    MemeLibraryAccess.instance.load().ignore();
  }

  /// Tells the host which sets this device holds whenever that changes.
  void _report(MemeLibrary library) {
    final available = [
      for (final ref in meme.sets)
        if (library.sets[ref.id] case final set?) set.ref,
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
  Widget build(BuildContext context) => ValueListenableBuilder<MemeLibrary?>(
    valueListenable: MemeLibraryAccess.instance.library,
    builder: (context, library, _) {
      if (library != null) _report(library);
      final missing = library?.missing(meme.sets) ?? const <MemeSetRef>[];
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            memePhaseText(context, meme),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (meme.round > 0)
            Text(context.tr('Runde {0} von {1}', [meme.round, meme.rounds])),
          const SizedBox(height: 12),
          if (missing.isNotEmpty)
            _MissingSets(missing: missing)
          else
            switch (meme.phase) {
              MemePhase.lobby => Text(
                context.tr('Bereit! Warte, bis die Spielleitung startet.'),
              ),
              MemePhase.writing => _Writing(
                key: ValueKey(
                  'meme-writing-${meme.round}-${meme.assignments[widget.state.playerId]}',
                ),
                state: widget.state,
              ),
              MemePhase.voting => _Voting(state: widget.state),
              MemePhase.roundResult => MemeResultsList(
                results: meme.results,
                game: widget.state.game!,
              ),
              MemePhase.finished => _Finished(state: widget.state),
            },
        ],
      );
    },
  );
}

class _MissingSets extends StatelessWidget {
  const _MissingSets({required this.missing});
  final List<MemeSetRef> missing;
  @override
  Widget build(BuildContext context) => Card(
    key: const ValueKey('meme-missing-sets'),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('Dir fehlen Meme-Sets'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            context.tr(
              'Die Bilder werden nicht übers Netz geschickt. Importiere die ZIP-Datei der Spielleitung, dann bist du bereit: {0}',
              [missing.map((ref) => ref.name).join(', ')],
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const ValueKey('meme-player-import'),
            onPressed: () => importMemeFiles(context, quizzes: const []),
            icon: const Icon(Icons.file_open_outlined),
            label: Text(context.tr('Meme-Sets importieren (ZIP)')),
          ),
        ],
      ),
    ),
  );
}

class _Writing extends StatefulWidget {
  const _Writing({required this.state, super.key});
  final PlayerSessionState state;
  @override
  State<_Writing> createState() => _WritingState();
}

/// The caption in progress, kept outside the view: a rebuilt view (a new
/// connection, another screen in between) continues with the texts and the
/// own extra text boxes of the same round and template.
({String key, List<String> texts, List<MemeExtraText> extras})? _keptCaption;

class _WritingState extends State<_Writing> {
  late final List<TextEditingController> texts;
  final extras = <(MemeTextBox, TextEditingController)>[];
  int? selectedExtra;
  Timer? _draft;
  Offset? _dragStart;
  MemeTextBox? _dragOriginal;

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
  );

  void _send({required bool done}) {
    if (imageId == null || !mounted) return;
    context.read<PlayerSessionCubit>().meme(
      MemeSubmitAction(entry: _entry(), done: done),
    );
  }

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
      return Text(context.tr('Du spielst diese Runde nicht mit.'));
    }
    final handedIn = meme.entries[playerId]?.imageId == template.id;
    final rerollsLeft = meme.rerolls - (meme.rerollsUsed[playerId] ?? 0);
    final boxes = template.effectiveBoxes;
    final entry = _entry();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Deadline(meme: meme),
        MemeView(
          key: const ValueKey('meme-editor-preview'),
          imageId: template.id,
          boxes: boxes,
          texts: entry.texts,
          extras: [
            for (final (box, controller) in extras)
              MemeExtraText(box: box, text: controller.text),
          ],
          showHints: true,
          overlay: handedIn
              ? null
              : (context, size) => Stack(
                  children: [
                    for (final (index, (box, _)) in extras.indexed)
                      Positioned.fromRect(
                        rect: Rect.fromLTRB(
                          box.left * size.width,
                          box.top * size.height,
                          box.right * size.width,
                          box.bottom * size.height,
                        ),
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: (event) => setState(() {
                            selectedExtra = index;
                            _dragStart = event.position;
                            _dragOriginal = box;
                          }),
                          onPointerMove: (event) {
                            final start = _dragStart;
                            final original = _dragOriginal;
                            if (start == null || original == null) return;
                            _setExtra(
                              index,
                              original.movedBy(
                                (event.position.dx - start.dx) / size.width,
                                (event.position.dy - start.dy) / size.height,
                              ),
                            );
                          },
                          onPointerUp: (_) => _dragStart = _dragOriginal = null,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: Theme.of(context).colorScheme.primary,
                                width: index == selectedExtra ? 2 : 1,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 12),
        if (handedIn)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Icon(Icons.check_circle),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.tr('Abgegeben. Warte auf die anderen.'),
                    ),
                  ),
                ],
              ),
            ),
          )
        else ...[
          for (final (index, box) in boxes.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                key: ValueKey('meme-text-$index'),
                controller: texts[index],
                maxLength: memeTextMaxLength,
                decoration: InputDecoration(
                  labelText: box.hint.isEmpty
                      ? context.tr('Text {0}', [index + 1])
                      : box.hint,
                  hintText: box.defaultText.isEmpty ? null : box.defaultText,
                ),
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
            spacing: 8,
            runSpacing: 8,
            children: [
              if (extras.length < meme.extraTexts)
                OutlinedButton.icon(
                  key: const ValueKey('meme-add-extra'),
                  onPressed: _addExtra,
                  icon: const Icon(Icons.add_comment_outlined),
                  label: Text(context.tr('Eigenen Text hinzufügen')),
                ),
              OutlinedButton.icon(
                key: const ValueKey('meme-reroll'),
                onPressed: rerollsLeft > 0
                    ? () => context.read<PlayerSessionCubit>().meme(
                        const MemeRerollAction(),
                      )
                    : null,
                icon: const Icon(Icons.casino_outlined),
                label: Text(context.tr('Neu ziehen ({0})', [rerollsLeft])),
              ),
              FilledButton.icon(
                key: const ValueKey('meme-submit'),
                onPressed: () {
                  _draft?.cancel();
                  _send(done: true);
                },
                icon: const Icon(Icons.send),
                label: Text(context.tr('Meme abgeben')),
              ),
            ],
          ),
        ],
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
    MemeTextBox resized(double factor) {
      final width = (box.width * factor).clamp(0.08, 1.0);
      final height = (box.height * factor).clamp(0.05, 1.0);
      final left = box.left.clamp(0.0, 1 - width);
      final top = box.top.clamp(0.0, 1 - height);
      return box.copyWith(
        left: left,
        top: top,
        right: left + width,
        bottom: top + height,
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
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
            MemeFontChips(
              selected: box.font,
              onSelected: (font) => onChanged(box.copyWith(font: font)),
            ),
            Wrap(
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
                for (final (icon, dx, dy, label) in [
                  (Icons.arrow_back, -0.03, 0.0, 'Nach links'),
                  (Icons.arrow_upward, 0.0, -0.03, 'Nach oben'),
                  (Icons.arrow_downward, 0.0, 0.03, 'Nach unten'),
                  (Icons.arrow_forward, 0.03, 0.0, 'Nach rechts'),
                ])
                  IconButton(
                    tooltip: context.tr(label),
                    icon: Icon(icon),
                    onPressed: () => onChanged(box.movedBy(dx, dy)),
                  ),
                IconButton(
                  tooltip: context.tr('Kleiner'),
                  icon: const Icon(Icons.zoom_out),
                  onPressed: () => onChanged(resized(0.85)),
                ),
                IconButton(
                  tooltip: context.tr('Größer'),
                  icon: const Icon(Icons.zoom_in),
                  onPressed: () => onChanged(resized(1.15)),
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
    );
  }
}

class _Deadline extends StatelessWidget {
  const _Deadline({required this.meme});
  final MemeState meme;
  @override
  Widget build(BuildContext context) {
    final deadline = meme.deadlineMicros;
    if (deadline == null) return const SizedBox.shrink();
    final cubit = context.read<PlayerSessionCubit>();
    return StreamBuilder<int>(
      stream: Stream.periodic(const Duration(milliseconds: 500), (i) => i),
      builder: (context, _) {
        final seconds = ((deadline - cubit.hostNowMicros()) / 1000000).ceil();
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            context.tr('Noch {0} s', [seconds < 0 ? 0 : seconds]),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        );
      },
    );
  }
}

class _Voting extends StatelessWidget {
  const _Voting({required this.state});
  final PlayerSessionState state;

  @override
  Widget build(BuildContext context) {
    final meme = state.game!.meme!;
    final entry = meme.currentEntry;
    final playerId = state.playerId;
    if (entry == null || playerId == null) return const SizedBox.shrink();
    final slot = '${meme.votingIndex}';
    final mine = meme.votes[slot]?[playerId];
    final buddy = meme.buddies[playerId];
    final buddyHere = buddy == slot;
    final buddyElsewhere = buddy != null && !buddyHere;
    void rate(MemeVote vote, {bool? giveBuddy}) =>
        context.read<PlayerSessionCubit>().meme(
          MemeRateAction(
            votingIndex: meme.votingIndex,
            vote: vote,
            buddy: giveBuddy ?? buddyHere,
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Deadline(meme: meme),
        MemeView.entry(entry, meme.templates[entry.imageId]),
        const SizedBox(height: 12),
        if (meme.ownMemeOnStage)
          Text(
            context.tr('Das ist dein Meme. Du bewertest es nicht.'),
            key: const ValueKey('meme-own'),
          )
        else ...[
          Row(
            children: [
              for (final (vote, icon, label) in [
                (MemeVote.like, Icons.thumb_up_alt_outlined, 'Like'),
                (MemeVote.neutral, Icons.sentiment_neutral, 'Neutral'),
                (MemeVote.dislike, Icons.thumb_down_alt_outlined, 'Dislike'),
              ])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Semantics(
                      selected: mine == vote,
                      child:
                          (mine == vote
                          ? FilledButton.icon
                          : OutlinedButton.icon)(
                            key: ValueKey('meme-vote-${vote.name}'),
                            onPressed: () => rate(vote),
                            icon: Icon(mine == vote ? Icons.check : icon),
                            label: Text(context.tr(label)),
                          ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Semantics(
            selected: buddyHere,
            child: OutlinedButton.icon(
              key: const ValueKey('meme-buddy'),
              onPressed: buddyElsewhere
                  ? null
                  : () => rate(
                      buddyHere ? (mine ?? MemeVote.like) : MemeVote.like,
                      giveBuddy: !buddyHere,
                    ),
              icon: Icon(buddyHere ? Icons.star : Icons.star_border),
              label: Text(
                buddyHere
                    ? context.tr('Dein Meme Buddy (zählt doppelt)')
                    : buddyElsewhere
                    ? context.tr('Meme Buddy schon vergeben')
                    : context.tr('Zum Meme Buddy machen'),
              ),
            ),
          ),
          if (buddy == null)
            Text(
              context.tr(
                'Vergib in jeder Runde einen Meme Buddy, sonst gibt es Abzug.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ],
    );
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
        ScoreboardView(game: game),
        const SizedBox(height: 16),
        for (final (index, round) in game.meme!.history.indexed) ...[
          Text(
            context.tr('Runde {0}', [index + 1]),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          MemeResultsList(results: round, game: game),
          const SizedBox(height: 16),
        ],
      ],
    );
  }
}
