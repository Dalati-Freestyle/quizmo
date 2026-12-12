/// What a player sees in a Meme-Party (#116): readiness and import in the
/// lobby, the caption editor with extra texts and rerolls, the rating with
/// Meme Buddy, the results. Loaded deferred by the player page.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/models/models.dart';
import '../../core/protocol/messages.dart';
import '../common/circus.dart';
import '../common/quizmo_theme.dart';
import '../common/scoreboard_view.dart';
import '../l10n/app_localizations.dart';
import '../player/player_session_cubit.dart';
import 'meme_host.dart';
import 'meme_library_access.dart';
import 'meme_library_ui.dart';
import 'meme_render.dart';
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
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final finished = meme.phase == MemePhase.finished;
      return LayoutBuilder(
        builder: (context, constraints) {
          // One readable column in the middle of a wide window.
          final side = math.max(
            QuizmoSpace.lg,
            (constraints.maxWidth - _maxColumnWidth) / 2,
          );
          return ListView(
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
                  child: Text(
                    context.tr('Runde {0} von {1}', [meme.round, meme.rounds]),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              Text(
                memePhaseText(context, meme),
                // The end of the party is one of the few big titles.
                style: finished
                    ? theme.textTheme.displaySmall?.copyWith(fontSize: 30)
                    : theme.textTheme.titleLarge,
              ),
              const SizedBox(height: QuizmoSpace.lg),
              if (missing.isNotEmpty)
                _MissingSets(missing: missing)
              else
                switch (meme.phase) {
                  MemePhase.lobby => _Notice(
                    icon: Icons.check_circle,
                    tone: _NoticeTone.success,
                    text: context.tr(
                      'Bereit! Warte, bis die Spielleitung startet.',
                    ),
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
                    celebrate: true,
                  ),
                  MemePhase.finished => _Finished(state: widget.state),
                },
            ],
          );
        },
      );
    },
  );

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
/// a tinted card.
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
    final (background, foreground, mark) = switch (tone) {
      _NoticeTone.success => (
        colors.successContainer,
        colors.onSuccessContainer,
        colors.success,
      ),
      _NoticeTone.stage => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
        scheme.onPrimaryContainer,
      ),
      _NoticeTone.quiet => (
        scheme.surfaceContainerHigh,
        scheme.onSurface,
        scheme.onSurfaceVariant,
      ),
    };
    return Card(
      color: background,
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        child: Row(
          children: [
            ExcludeSemantics(child: Icon(icon, size: 28, color: mark)),
            const SizedBox(width: QuizmoSpace.md),
            Expanded(
              child: Text(
                text,
                key: textKey,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: foreground,
                  height: 1.3,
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
  const _MissingSets({required this.missing});
  final List<MemeSetRef> missing;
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
                'Die Bilder werden nicht übers Netz geschickt. Importiere die ZIP-Datei der Spielleitung, dann bist du bereit: {0}',
                [missing.map((ref) => ref.name).join(', ')],
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const SizedBox(height: QuizmoSpace.lg),
            FilledButton.icon(
              key: const ValueKey('meme-player-import'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: () => importMemeFiles(context, quizzes: const []),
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

  /// The player proposes the own extra boxes as the template's text boxes.
  bool _suggest = false;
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
    final entry = _entry();
    context.read<PlayerSessionCubit>().meme(
      MemeSubmitAction(
        entry: entry,
        done: done,
        suggestBoxes: done && _suggest && entry.extras.isNotEmpty,
      ),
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
      return _Notice(
        icon: Icons.event_seat_outlined,
        tone: _NoticeTone.quiet,
        text: context.tr('Du spielst diese Runde nicht mit.'),
      );
    }
    final colors = QuizmoColors.of(context);
    final handedIn = meme.entries[playerId]?.imageId == template.id;
    final rerollsLeft = meme.rerolls - (meme.rerollsUsed[playerId] ?? 0);
    final boxes = template.effectiveBoxes;
    final entry = _entry();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Deadline(meme: meme),
        _Stage(
          child: MemeFrame(
            child: MemeView(
              key: const ValueKey('meme-editor-preview'),
              imageId: template.id,
              boxes: boxes,
              texts: entry.texts,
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
                                    (event.position.dy - start.dy) /
                                        size.height,
                                  ),
                                );
                              },
                              onPointerUp: (_) =>
                                  _dragStart = _dragOriginal = null,
                              // Gold on a dark hairline: an edge that shows on
                              // any picture; the selected box has the thick one.
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border.all(color: colors.onMarquee),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(1),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: colors.marquee,
                                        width: index == selectedExtra ? 3 : 1.5,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
        ),
        const SizedBox(height: QuizmoSpace.sm),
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
            spacing: QuizmoSpace.sm,
            runSpacing: QuizmoSpace.sm,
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
            ],
          ),
          if (entry.extras.isNotEmpty)
            CheckboxListTile(
              key: const ValueKey('meme-suggest-boxes'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _suggest,
              onChanged: (value) => setState(() => _suggest = value ?? false),
              title: Text(
                context.tr('Meine Textfelder für diese Vorlage vorschlagen'),
              ),
              subtitle: Text(
                context.tr(
                  'Die Spielleitung sieht die Felder (ohne deine Texte) und kann sie für alle übernehmen.',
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
      ),
    );
  }
}

/// The clock of the phase: a fuse that burns down and the seconds next to
/// it. Nothing without a time limit.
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
      builder: (context, seconds) {
        final scheme = Theme.of(context).colorScheme;
        // Calm while there is time, the red accent for the last seconds.
        final urgent = seconds <= 5;
        final (background, foreground, border) = urgent
            ? (scheme.tertiary, scheme.onTertiary, scheme.tertiary)
            : (
                scheme.surfaceContainerHigh,
                scheme.onSurface,
                scheme.outlineVariant,
              );
        return Padding(
          padding: const EdgeInsets.only(bottom: QuizmoSpace.md),
          child: Row(
            children: [
              Expanded(
                child: total > 0
                    ? FuseBar(
                        remaining: seconds / total,
                        urgent: urgent,
                        height: 8,
                      )
                    : const SizedBox.shrink(),
              ),
              const SizedBox(width: QuizmoSpace.md),
              AnimatedContainer(
                duration: QuizmoMotion.of(context, QuizmoMotion.base),
                padding: const EdgeInsets.symmetric(
                  horizontal: QuizmoSpace.md,
                  vertical: QuizmoSpace.sm,
                ),
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(QuizmoRadius.pill),
                  border: Border.all(color: border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(
                      child: Icon(
                        urgent ? Icons.timer : Icons.timer_outlined,
                        size: 18,
                        color: foreground,
                      ),
                    ),
                    const SizedBox(width: QuizmoSpace.xs),
                    Text(
                      context.tr('Noch {0} s', [seconds]),
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.25,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: foreground,
                      ),
                    ),
                  ],
                ),
              ),
            ],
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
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
    final picture = MemeFrame(
      child: MemeView.entry(entry, meme.templates[entry.imageId]),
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
          ? context.tr('Dein Meme Buddy (zählt doppelt)')
          : buddyElsewhere
          ? context.tr('Meme Buddy schon vergeben')
          : context.tr('Zum Meme Buddy machen'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Deadline(meme: meme),
        if (meme.ownMemeOnStage) ...[
          // The own meme on stage: the show sign lights up for a moment.
          _Stage(
            child: MarqueeFrame(
              chaseFor: const Duration(milliseconds: 2600),
              chaseKey: meme.votingIndex,
              child: picture,
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          _Notice(
            icon: Icons.theater_comedy,
            tone: _NoticeTone.stage,
            text: context.tr('Das ist dein Meme. Du bewertest es nicht.'),
            textKey: const ValueKey('meme-own'),
          ),
        ] else ...[
          _Stage(child: picture),
          const SizedBox(height: QuizmoSpace.lg),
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
          if (buddy == null)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.sm),
              child: Text(
                context.tr(
                  'Vergib in jeder Runde einen Meme Buddy, sonst gibt es Abzug.',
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
        const SizedBox(height: QuizmoSpace.lg),
        Align(
          alignment: Alignment.centerLeft,
          child: MemeExportAllButton(game: game),
        ),
        const SizedBox(height: QuizmoSpace.xl),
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
