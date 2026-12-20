/// The host's look at the templates of a Meme-Party (#116): every template
/// of the played sets, filtered to the ones players found bad or proposed
/// text boxes for; a suggestion is applied (library and running game) or
/// discarded, the boxes can also be edited by hand.
///
/// The list is built row by row as it scrolls: a server set may hold
/// thousands of templates, and only the pictures on screen are loaded.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_box_editor.dart';
import 'meme_library_access.dart';
import 'meme_server_access.dart';
import 'meme_view.dart';
import 'meme_look.dart';

/// Opens the template view; shows what is waiting for the host.
class MemeTemplateReviewButton extends StatelessWidget {
  /// Creates the button for the Meme-Party of [meme].
  const MemeTemplateReviewButton({
    required this.meme,
    required this.engine,
    super.key,
  });

  final MemeState meme;
  final QuizEngineBloc engine;

  @override
  Widget build(BuildContext context) {
    final bad = meme.templates.keys
        .where((id) => meme.verdictsOf(id).bad > 0)
        .length;
    final suggested = meme.boxSuggestions.length;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: QuizmoSpace.md,
      runSpacing: QuizmoSpace.xs,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('meme-template-review'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  MemeLook(child: MemeTemplateReviewPage(engine: engine)),
            ),
          ),
          icon: const Icon(Icons.collections_outlined),
          label: Text(
            context.tr('Vorlagen ansehen ({0})', [meme.templates.length]),
          ),
        ),
        if (bad > 0 || suggested > 0)
          Text(
            context.tr('{0} schlecht bewertet · {1} Feldvorschläge', [
              bad,
              suggested,
            ]),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}

/// Which templates the review shows.
enum MemeTemplateFilter {
  all,

  /// At least one player found it bad.
  badlyRated,

  /// Players proposed text boxes.
  suggestions,
}

/// Every template of the played sets with the players' verdicts and box
/// suggestions.
class MemeTemplateReviewPage extends StatefulWidget {
  /// Opens the review for the game of [engine].
  const MemeTemplateReviewPage({required this.engine, super.key});

  final QuizEngineBloc engine;

  @override
  State<MemeTemplateReviewPage> createState() => _MemeTemplateReviewPageState();
}

class _MemeTemplateReviewPageState extends State<MemeTemplateReviewPage> {
  var filter = MemeTemplateFilter.all;

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<QuizEngineBloc, QuizEngineState>(
    bloc: widget.engine,
    builder: (context, state) {
      final meme = state.game.meme;
      final theme = Theme.of(context);
      if (meme == null) return const Scaffold();
      bool shows(String id, MemeTemplateFilter filter) => switch (filter) {
        MemeTemplateFilter.all => true,
        MemeTemplateFilter.badlyRated => meme.verdictsOf(id).bad > 0,
        MemeTemplateFilter.suggestions => meme.suggestionsFor(id).isNotEmpty,
      };
      // Most bad verdicts first, then most suggestions.
      final ids = meme.templates.keys.where((id) => shows(id, filter)).toList()
        ..sort((a, b) {
          final bad = meme.verdictsOf(b).bad.compareTo(meme.verdictsOf(a).bad);
          if (bad != 0) return bad;
          return meme
              .suggestionsFor(b)
              .length
              .compareTo(meme.suggestionsFor(a).length);
        });
      final filters = Wrap(
        spacing: QuizmoSpace.sm,
        runSpacing: QuizmoSpace.xs,
        children: [
          for (final (value, label) in [
            (MemeTemplateFilter.all, 'Alle ({0})'),
            (MemeTemplateFilter.badlyRated, 'Schlecht bewertet ({0})'),
            (MemeTemplateFilter.suggestions, 'Feldvorschläge ({0})'),
          ])
            ChoiceChip(
              key: ValueKey('meme-review-filter-${value.name}'),
              selected: filter == value,
              onSelected: (_) => setState(() => filter = value),
              label: Text(
                context.tr(label, [
                  meme.templates.keys.where((id) => shows(id, value)).length,
                ]),
              ),
            ),
        ],
      );
      Widget tile(String id) => _TemplateTile(
        key: ValueKey('meme-review-$id'),
        meme: meme,
        template: meme.templates[id]!,
        onOpen: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MemeLook(
              child: MemeTemplateDetailPage(engine: widget.engine, imageId: id),
            ),
          ),
        ),
      );
      return MemeServerPictures.forParty(
        meme,
        child: Scaffold(
          appBar: AppBar(title: Text(context.tr('Meme-Vorlagen'))),
          body: LayoutBuilder(
            builder: (context, constraints) {
              // As many tiles next to each other as fit; the rows are
              // built lazily, so only the templates on screen exist (and
              // only their pictures are loaded).
              const gap = QuizmoSpace.md;
              final width = constraints.maxWidth - 2 * QuizmoSpace.lg;
              final columns = math.max(
                1,
                ((width + gap) / (_TemplateTile.width + gap)).floor(),
              );
              final rows = (ids.length / columns).ceil();
              return ListView.builder(
                padding: const EdgeInsets.all(QuizmoSpace.lg),
                itemCount: 1 + math.max(1, rows),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: QuizmoSpace.lg),
                      child: filters,
                    );
                  }
                  if (ids.isEmpty) {
                    return Text(
                      context.tr('Keine Vorlagen in dieser Auswahl.'),
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    );
                  }
                  final row = ids.skip((index - 1) * columns).take(columns);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: gap),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final (place, id) in row.indexed) ...[
                          if (place > 0) const SizedBox(width: gap),
                          Flexible(child: tile(id)),
                        ],
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      );
    },
  );
}

class _TemplateTile extends StatelessWidget {
  const _TemplateTile({
    required this.meme,
    required this.template,
    required this.onOpen,
    super.key,
  });

  final MemeState meme;
  final MemeImage template;
  final VoidCallback onOpen;

  /// Width of a tile.
  static const double width = 220;

  @override
  Widget build(BuildContext context) {
    final verdicts = meme.verdictsOf(template.id);
    final suggestions = meme.suggestionsFor(template.id).length;
    return SizedBox(
      width: width,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(QuizmoSpace.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: Center(
                    heightFactor: 1,
                    child: MemeFrame(
                      radius: QuizmoRadius.sm,
                      child: MemeBoxesPreview(
                        imageId: template.id,
                        boxes: template.effectiveBoxes,
                        crop: template.crop,
                        template: template,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: QuizmoSpace.sm),
                MemeVerdictLine(
                  good: verdicts.good,
                  bad: verdicts.bad,
                  suggestions: suggestions,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Good and bad verdicts and the number of box suggestions, with icons and
/// words (never colour alone).
class MemeVerdictLine extends StatelessWidget {
  /// Creates the line.
  const MemeVerdictLine({
    required this.good,
    required this.bad,
    required this.suggestions,
    super.key,
  });

  final int good;
  final int bad;
  final int suggestions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium;
    Widget item(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(child: Icon(icon, size: 18)),
        const SizedBox(width: 4),
        Text(text, style: style),
      ],
    );
    return Semantics(
      label: context.tr('{0} gut, {1} schlecht, {2} Feldvorschläge', [
        good,
        bad,
        suggestions,
      ]),
      child: ExcludeSemantics(
        child: Wrap(
          spacing: QuizmoSpace.md,
          runSpacing: QuizmoSpace.xs,
          children: [
            item(Icons.thumb_up_alt_outlined, '$good'),
            item(Icons.thumb_down_alt_outlined, '$bad'),
            item(Icons.view_quilt_outlined, '$suggestions'),
          ],
        ),
      ),
    );
  }
}

/// [imageId] with the outlines of [boxes] and their sample texts, so the
/// host sees where texts would go.
class MemeBoxesPreview extends StatelessWidget {
  /// Draws the preview.
  const MemeBoxesPreview({
    required this.imageId,
    required this.boxes,
    this.crop,
    this.template,
    super.key,
  });

  final String imageId;
  final List<MemeTextBox> boxes;

  /// The part of the picture the [boxes] stand on, `null`: all of it.
  final MemeCrop? crop;

  /// What the game knows about the template (for a picture that is loaded
  /// from the server).
  final MemeImage? template;

  @override
  Widget build(BuildContext context) {
    final colors = QuizmoColors.of(context);
    return MemeView(
      imageId: imageId,
      boxes: boxes,
      crop: crop,
      template: template,
      showHints: true,
      overlay: (context, size) => Stack(
        children: [
          for (final box in boxes)
            Positioned.fromRect(
              rect: Rect.fromLTRB(
                box.left * size.width,
                box.top * size.height,
                box.right * size.width,
                box.bottom * size.height,
              ),
              child: Transform.rotate(
                angle: box.rotation * 3.141592653589793 / 180,
                child: IgnorePointer(
                  // The accent on a dark hairline: visible on any picture.
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: colors.onMarquee),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(1),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: colors.marquee, width: 1.5),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One template: its current boxes, the verdicts and every box suggestion
/// to apply or discard.
class MemeTemplateDetailPage extends StatelessWidget {
  /// Opens [imageId] of the game of [engine].
  const MemeTemplateDetailPage({
    required this.engine,
    required this.imageId,
    super.key,
  });

  final QuizEngineBloc engine;
  final String imageId;

  /// Gives the template [boxes] on [crop] in this device's library and the game. A
  /// template that only lives on the server changes for this game only.
  Future<void> _apply(List<MemeTextBox> boxes, MemeCrop? crop) async {
    await MemeLibraryAccess.instance.update(
      (library) => switch (library.images[imageId]) {
        // The boxes belong to the picture: no new set version.
        final image? => library.withImage(image.withLayout(boxes, crop)),
        null => library,
      },
    );
    engine.add(ApplyMemeBoxesEvent(imageId: imageId, boxes: boxes, crop: crop));
  }

  Future<void> _edit(BuildContext context, MemeImage current) async {
    final library = await MemeLibraryAccess.instance.load();
    var image = library.images[imageId];
    if (image == null && engine.state.game.meme?.usesServerSets == true) {
      // The editor needs the picture: the one of a server set is loaded.
      try {
        image = await MemeServerAccess.instance.loadPicture(
          imageId,
          template: current,
        );
      } on Object {
        image = null;
      }
    }
    if (image == null || !context.mounted) return;
    final picture = image;
    final edited = await Navigator.of(context).push<MemeImage>(
      MaterialPageRoute(
        builder: (_) => MemeLook(
          child: MemeBoxEditorPage(
            image: picture.withLayout(current.boxes, current.crop),
          ),
        ),
      ),
    );
    if (edited != null) await _apply(edited.boxes, edited.crop);
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<QuizEngineBloc, QuizEngineState>(
    bloc: engine,
    builder: (context, state) {
      final game = state.game;
      final meme = game.meme;
      final template = meme?.templates[imageId];
      if (meme == null || template == null) return const Scaffold();
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final verdicts = meme.verdictsOf(imageId);
      final suggestions = meme.suggestionsFor(imageId);
      // Texts in progress or on stage belong to the boxes they were
      // written for.
      final locked =
          meme.phase == MemePhase.writing || meme.phase == MemePhase.voting;
      final verdictNames = [
        for (final MapEntry(key: player, value: verdict)
            in (meme.templateVerdicts[imageId] ?? const {}).entries)
          '${game.players[player]?.name ?? player}: ${context.tr(verdict == MemeTemplateVerdict.good ? 'gut' : 'schlecht')}',
      ];
      Widget picture(List<MemeTextBox> boxes, MemeCrop? crop) => ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320),
        child: Center(
          heightFactor: 1,
          child: MemeFrame(
            child: MemeBoxesPreview(
              imageId: imageId,
              boxes: boxes,
              crop: crop,
              template: template,
            ),
          ),
        ),
      );
      return MemeServerPictures.forParty(
        meme,
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              template.name.isEmpty ? context.tr('Vorlage') : template.name,
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.all(QuizmoSpace.lg),
            children: [
              Text(
                context.tr('Aktuelle Textfelder'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: QuizmoSpace.sm),
              picture(template.effectiveBoxes, template.crop),
              const SizedBox(height: QuizmoSpace.sm),
              MemeVerdictLine(
                good: verdicts.good,
                bad: verdicts.bad,
                suggestions: suggestions.length,
              ),
              if (verdictNames.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: QuizmoSpace.xs),
                  child: Text(
                    verdictNames.join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              const SizedBox(height: QuizmoSpace.md),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const ValueKey('meme-review-edit'),
                  onPressed: locked ? null : () => _edit(context, template),
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(context.tr('Textfelder bearbeiten')),
                ),
              ),
              if (locked)
                Padding(
                  padding: const EdgeInsets.only(top: QuizmoSpace.sm),
                  child: Text(
                    context.tr(
                      'Während einer Runde bleiben die Textfelder, wie sie sind. Übernehmen geht nach der Runde.',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              const Divider(height: QuizmoSpace.xl),
              Text(
                context.tr('Feldvorschläge'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: QuizmoSpace.sm),
              if (suggestions.isEmpty)
                Text(
                  context.tr('Noch keine Vorschläge.'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              for (final suggestion in suggestions)
                Card(
                  key: ValueKey('meme-suggestion-${suggestion.playerId}'),
                  child: Padding(
                    padding: const EdgeInsets.all(QuizmoSpace.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        picture(suggestion.boxes, suggestion.crop),
                        const SizedBox(height: QuizmoSpace.sm),
                        Text(
                          context.tr('Von {0}, Runde {1}: {2} Textfelder', [
                            game.players[suggestion.playerId]?.name ??
                                suggestion.playerId,
                            suggestion.round,
                            suggestion.boxes.length,
                          ]),
                        ),
                        if (suggestion.crop != template.crop)
                          Text(context.tr('Mit neuem Zuschnitt')),
                        const SizedBox(height: QuizmoSpace.sm),
                        Wrap(
                          spacing: QuizmoSpace.sm,
                          runSpacing: QuizmoSpace.xs,
                          children: [
                            FilledButton.icon(
                              key: ValueKey(
                                'meme-suggestion-apply-${suggestion.playerId}',
                              ),
                              onPressed: locked
                                  ? null
                                  : () => _apply(
                                      suggestion.boxes,
                                      suggestion.crop,
                                    ),
                              icon: const Icon(Icons.check),
                              label: Text(context.tr('Übernehmen')),
                            ),
                            OutlinedButton.icon(
                              key: ValueKey(
                                'meme-suggestion-dismiss-${suggestion.playerId}',
                              ),
                              onPressed: () => engine.add(
                                DismissMemeSuggestionEvent(
                                  imageId: imageId,
                                  playerId: suggestion.playerId,
                                ),
                              ),
                              icon: const Icon(Icons.close),
                              label: Text(context.tr('Verwerfen')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
