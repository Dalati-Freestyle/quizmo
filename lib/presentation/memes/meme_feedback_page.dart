/// The one place for what players said about meme templates (#140): every
/// template of the library with verdicts or box proposals, over every party.
/// The host sees how many found a template good or bad and which boxes they
/// proposed (removed, added, moved), and decides: take a proposal, drop it,
/// discard the feedback, or remove templates from every set; several
/// templates at once through the selection.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_library_access.dart';
import 'meme_view.dart';

/// Which templates the page lists.
enum MemeFeedbackFilter {
  /// Bad verdicts the host has not dealt with yet, the worst first.
  bad,

  /// Box proposals waiting.
  proposals,

  /// Every template with feedback.
  all,
}

/// How many templates of [library] wait for the host (bad or proposals).
({int bad, int proposals}) memeFeedbackCounts(MemeLibrary library) => (
  // What the host kept while tidying up (#196) is dealt with.
  bad: library.feedback.values.where((f) => f.openBad > 0).length,
  proposals: library.feedback.values
      .where((f) => f.proposals.isNotEmpty)
      .length,
);

class MemeFeedbackPage extends StatefulWidget {
  const MemeFeedbackPage({
    this.quizzes = const [],
    this.saveQuizzes,
    super.key,
  });

  /// The quiz library: Meme-Party quizzes follow the sets when templates
  /// are removed.
  final List<Quiz> quizzes;
  final Future<void> Function(List<Quiz> changed)? saveQuizzes;

  @override
  State<MemeFeedbackPage> createState() => _MemeFeedbackPageState();
}

class _MemeFeedbackPageState extends State<MemeFeedbackPage> {
  var filter = MemeFeedbackFilter.bad;
  final selected = <String>{};

  MemeLibraryAccess get _access => MemeLibraryAccess.instance;

  Future<void> _change(MemeLibrary Function(MemeLibrary) change) =>
      _access.update(
        change,
        quizzes: widget.quizzes,
        followQuizzes: widget.saveQuizzes,
      );

  Future<void> _removeTemplates(Set<String> ids) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          context.tr('{0} Vorlagen aus allen Sets entfernen?', [ids.length]),
        ),
        content: Text(
          context.tr(
            'Die Vorlagen verschwinden aus jedem Set (neue Set-Version). Die Bilder bleiben bis zum Leeren des Papierkorbs erhalten.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('Abbrechen')),
          ),
          FilledButton(
            key: const ValueKey('meme-feedback-remove-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('Entfernen')),
          ),
        ],
      ),
    );
    if (go != true) return;
    await _change((library) => library.removeTemplates(ids));
    setState(() => selected.removeAll(ids));
  }

  Future<void> _discard(Set<String> ids) async {
    await _change((library) {
      var next = library;
      for (final id in ids) {
        // How often it was played and checked is no feedback to deal with.
        next = next.withTemplateFeedback(id, next.feedback[id]?.discarded());
      }
      return next;
    });
    setState(() => selected.removeAll(ids));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _access.ready,
    builder: (context, _) => ValueListenableBuilder<MemeLibrary?>(
      valueListenable: _access.library,
      builder: (context, library, _) => _page(context, library),
    ),
  );

  Widget _page(BuildContext context, MemeLibrary? library) {
    final theme = Theme.of(context);
    if (library == null) {
      return Scaffold(
        appBar: AppBar(title: Text(context.tr('Vorlagen-Feedback'))),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    bool shows(MemeTemplateFeedback feedback) => switch (filter) {
      MemeFeedbackFilter.bad => feedback.openBad > 0,
      MemeFeedbackFilter.proposals => feedback.proposals.isNotEmpty,
      MemeFeedbackFilter.all => !feedback.isEmpty,
    };
    final ids =
        [
          for (final entry in library.feedback.entries)
            if (shows(entry.value)) entry.key,
        ]..sort((a, b) {
          final fa = library.feedback[a]!;
          final fb = library.feedback[b]!;
          final bad = fb.bad.compareTo(fa.bad);
          if (bad != 0) return bad;
          final share = fb.badShare.compareTo(fa.badShare);
          if (share != 0) return share;
          return fb.proposals.length.compareTo(fa.proposals.length);
        });
    selected.retainAll(library.feedback.keys);
    final counts = memeFeedbackCounts(library);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Vorlagen-Feedback'))),
      bottomNavigationBar: selected.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(QuizmoSpace.md),
                child: Wrap(
                  spacing: QuizmoSpace.sm,
                  runSpacing: QuizmoSpace.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      context.tr('{0} ausgewählt', [selected.length]),
                      style: theme.textTheme.titleSmall,
                    ),
                    FilledButton.icon(
                      key: const ValueKey('meme-feedback-remove-selected'),
                      onPressed: () => _removeTemplates({...selected}),
                      icon: const Icon(Icons.remove_circle_outline),
                      label: Text(context.tr('Aus allen Sets entfernen')),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('meme-feedback-discard-selected'),
                      onPressed: () => _discard({...selected}),
                      icon: const Icon(Icons.done_all),
                      label: Text(context.tr('Feedback verwerfen')),
                    ),
                    TextButton(
                      onPressed: () => setState(selected.clear),
                      child: Text(context.tr('Auswahl aufheben')),
                    ),
                  ],
                ),
              ),
            ),
      body: ListView(
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        children: [
          Text(
            context.tr(
              'Was Spieler in allen Meme-Partys zu den Vorlagen gesagt haben: Bewertungen und Vorschläge für Textfelder (entfernte, neue oder verschobene Felder). Ohne Spielernamen.',
            ),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: QuizmoSpace.md),
          Wrap(
            spacing: QuizmoSpace.sm,
            runSpacing: QuizmoSpace.xs,
            children: [
              for (final (value, label) in [
                (
                  MemeFeedbackFilter.bad,
                  context.tr('Schlecht bewertet ({0})', [counts.bad]),
                ),
                (
                  MemeFeedbackFilter.proposals,
                  context.tr('Feldvorschläge ({0})', [counts.proposals]),
                ),
                (
                  MemeFeedbackFilter.all,
                  context.tr('Alles ({0})', [
                    library.feedback.values.where((f) => !f.isEmpty).length,
                  ]),
                ),
              ])
                ChoiceChip(
                  key: ValueKey('meme-feedback-filter-${value.name}'),
                  label: Text(label),
                  selected: filter == value,
                  onSelected: (_) => setState(() => filter = value),
                ),
              if (ids.isNotEmpty)
                ActionChip(
                  key: const ValueKey('meme-feedback-select-all'),
                  avatar: const Icon(Icons.select_all, size: 18),
                  label: Text(context.tr('Alle auswählen')),
                  onPressed: () => setState(() => selected.addAll(ids)),
                ),
            ],
          ),
          const SizedBox(height: QuizmoSpace.lg),
          if (ids.isEmpty)
            Padding(
              padding: const EdgeInsets.all(QuizmoSpace.xl),
              child: Text(
                context.tr('Hier ist gerade nichts zu tun.'),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ),
          for (final id in ids)
            _FeedbackCard(
              key: ValueKey('meme-feedback-$id'),
              library: library,
              imageId: id,
              feedback: library.feedback[id]!,
              selected: selected.contains(id),
              onSelected: (value) => setState(
                () => value ? selected.add(id) : selected.remove(id),
              ),
              onApply: (proposal) =>
                  _change((l) => l.applyProposal(id, proposal)),
              onDropProposal: (proposal) => _change(
                (l) => l.withTemplateFeedback(
                  id,
                  l.feedback[id]?.withoutProposal(proposal),
                ),
              ),
              onDiscard: () => _discard({id}),
              onRemove: () => _removeTemplates({id}),
            ),
        ],
      ),
    );
  }
}

class _FeedbackCard extends StatelessWidget {
  const _FeedbackCard({
    required this.library,
    required this.imageId,
    required this.feedback,
    required this.selected,
    required this.onSelected,
    required this.onApply,
    required this.onDropProposal,
    required this.onDiscard,
    required this.onRemove,
    super.key,
  });

  final MemeLibrary library;
  final String imageId;
  final MemeTemplateFeedback feedback;
  final bool selected;
  final ValueChanged<bool> onSelected;
  final ValueChanged<MemeBoxProposal> onApply;
  final ValueChanged<MemeBoxProposal> onDropProposal;
  final VoidCallback onDiscard;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final image = library.images[imageId];
    final sets = [
      for (final set in library.sortedSets)
        if (set.imageIds.contains(imageId)) set.name,
    ];
    final total = feedback.good + feedback.bad;
    return Card(
      margin: const EdgeInsets.only(bottom: QuizmoSpace.md),
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(QuizmoRadius.md),
              side: BorderSide(color: theme.colorScheme.primary, width: 2),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  key: ValueKey('meme-feedback-select-$imageId'),
                  value: selected,
                  onChanged: (value) => onSelected(value ?? false),
                ),
                SizedBox(
                  width: 120,
                  height: 90,
                  child: image == null
                      ? Icon(
                          Icons.cloud_outlined,
                          color: theme.colorScheme.onSurfaceVariant,
                        )
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(QuizmoRadius.sm),
                          child: MemeStill(image: image, fit: BoxFit.contain),
                        ),
                ),
                const SizedBox(width: QuizmoSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        image?.name.isNotEmpty ?? false
                            ? image!.name
                            : context.tr('Vorlage'),
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        image == null
                            ? context.tr(
                                'Liegt nicht in dieser Bibliothek (Server-Set).',
                              )
                            : sets.isEmpty
                            ? context.tr('In keinem Set mehr.')
                            : context.tr('In: {0}', [sets.join(', ')]),
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: QuizmoSpace.xs),
                      // Counts as words and icons, not only colour.
                      Wrap(
                        spacing: QuizmoSpace.md,
                        children: [
                          _Count(
                            icon: Icons.thumb_up_alt_outlined,
                            text: context.tr('{0} gut', [feedback.good]),
                          ),
                          _Count(
                            icon: Icons.thumb_down_alt_outlined,
                            text: context.tr('{0} schlecht', [feedback.bad]),
                            strong: feedback.bad > 0,
                          ),
                          if (total > 0)
                            Text(
                              context.tr('{0} % schlecht', [
                                (feedback.badShare * 100).round(),
                              ]),
                              style: theme.textTheme.bodySmall,
                            ),
                          for (final (icon, text) in memePlayFacts(
                            context,
                            feedback,
                          ))
                            _Count(icon: icon, text: text),
                          if (feedback.proposals.isNotEmpty)
                            _Count(
                              icon: Icons.text_fields,
                              text: context.tr('{0} Feldvorschläge', [
                                feedback.proposals.length,
                              ]),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            for (final proposal in feedback.proposals)
              _ProposalRow(
                image: image,
                // On the proposed crop, so only real changes count.
                current: image?.boxesIn(proposal.crop) ?? const [],
                proposal: proposal,
                onApply: image == null ? null : () => onApply(proposal),
                onDrop: () => onDropProposal(proposal),
              ),
            const SizedBox(height: QuizmoSpace.sm),
            Wrap(
              spacing: QuizmoSpace.sm,
              runSpacing: QuizmoSpace.xs,
              alignment: WrapAlignment.end,
              children: [
                TextButton.icon(
                  key: ValueKey('meme-feedback-discard-$imageId'),
                  onPressed: onDiscard,
                  icon: const Icon(Icons.done),
                  label: Text(context.tr('Feedback verwerfen')),
                ),
                if (image != null && sets.isNotEmpty)
                  OutlinedButton.icon(
                    key: ValueKey('meme-feedback-remove-$imageId'),
                    onPressed: onRemove,
                    icon: const Icon(Icons.remove_circle_outline),
                    label: Text(context.tr('Aus allen Sets entfernen')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// How often a template was used, drawn away and checked (#219, #220), as
/// icon and words; only what happened.
List<(IconData, String)> memePlayFacts(
  BuildContext context,
  MemeTemplateFeedback feedback,
) => [
  if (feedback.used > 0)
    (Icons.mood, context.tr('{0}× benutzt', [feedback.used])),
  if (feedback.rerolled > 0)
    (Icons.casino_outlined, context.tr('{0}× weggerollt', [feedback.rerolled])),
  if (feedback.reviews > 0)
    (Icons.fact_check_outlined, context.tr('{0}× geprüft', [feedback.reviews])),
];

class _Count extends StatelessWidget {
  const _Count({required this.icon, required this.text, this.strong = false});

  final IconData icon;
  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 16),
      const SizedBox(width: 4),
      Text(text, style: TextStyle(fontWeight: strong ? FontWeight.w700 : null)),
    ],
  );
}

/// One proposal: the template with the proposed boxes, what changes, how
/// many players proposed it.
class _ProposalRow extends StatelessWidget {
  const _ProposalRow({
    required this.image,
    required this.current,
    required this.proposal,
    required this.onApply,
    required this.onDrop,
  });

  final MemeImage? image;
  final List<MemeTextBox> current;
  final MemeBoxProposal proposal;
  final VoidCallback? onApply;
  final VoidCallback onDrop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final removed = current
        .where((box) => !proposal.boxes.contains(box))
        .length;
    final added = proposal.boxes.where((box) => !current.contains(box)).length;
    final preview = SizedBox(
      width: 160,
      child: image == null
          ? const SizedBox.shrink()
          : MemeView(
              imageId: image!.id,
              template: image,
              boxes: proposal.boxes,
              crop: proposal.crop,
              texts: [for (final _ in proposal.boxes) 'Text'],
            ),
    );
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.tr(
            proposal.count == 1
                ? '1 Spieler schlägt {0} Felder vor'
                : '{1} Spieler schlagen {0} Felder vor',
            [proposal.boxes.length, proposal.count],
          ),
          style: theme.textTheme.titleSmall,
        ),
        Text(
          context.tr('{0} entfernt, {1} neu oder verschoben', [removed, added]),
          style: theme.textTheme.bodySmall,
        ),
        if (proposal.crop != image?.crop)
          Text(
            context.tr('Mit neuem Zuschnitt'),
            style: theme.textTheme.bodySmall,
          ),
        const SizedBox(height: QuizmoSpace.xs),
        Wrap(
          spacing: QuizmoSpace.sm,
          children: [
            FilledButton.tonal(
              key: ValueKey('meme-feedback-apply-${proposal.hashCode}'),
              // Only as wide as its label: the theme stretches buttons.
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: onApply,
              child: Text(context.tr('Übernehmen')),
            ),
            TextButton(onPressed: onDrop, child: Text(context.tr('Verwerfen'))),
          ],
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: QuizmoSpace.md),
      // On a phone the preview stands above the text; side by side the
      // buttons had too little room and broke inside their words.
      child: LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth < 480
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  preview,
                  const SizedBox(height: QuizmoSpace.sm),
                  details,
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(width: 48),
                  preview,
                  const SizedBox(width: QuizmoSpace.md),
                  Expanded(child: details),
                ],
              ),
      ),
    );
  }
}
