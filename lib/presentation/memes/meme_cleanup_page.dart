/// The clean up of the meme library (#196), one card at a time: swipe right
/// to keep a template, left to delete it, or edit its text boxes. Every
/// gesture has a button and a key. The library changes only when the summary
/// at the end is applied; until then every decision is remembered, so the page
/// goes on where it was left (#200).
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/data/meme_cleanup_progress.dart';
import '../../core/engine/meme_cleanup.dart';
import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_box_editor.dart';
import 'meme_feedback_page.dart';
import 'meme_library_access.dart';
import 'meme_library_store.dart';
import 'meme_look.dart';
import 'meme_view.dart';

/// Share of the card's width a swipe must reach to count.
const _swipeShare = 0.25;

/// Speed (pixels per second) at which a short swipe counts as well.
const _swipeVelocity = 800.0;

/// The progress of this device; one object, so a page opened again waits for
/// what the last one is still writing.
final MemeCleanupProgress _deviceProgress = createMemeCleanupProgress();

/// Goes through the templates of the whole library.
class MemeCleanupPage extends StatefulWidget {
  /// Opens the clean up.
  const MemeCleanupPage({
    this.quizzes = const [],
    this.saveQuizzes,
    this.progress,
    super.key,
  });

  /// The quiz library: Meme-Party quizzes follow the sets.
  final List<Quiz> quizzes;
  final Future<void> Function(List<Quiz> changed)? saveQuizzes;

  /// Where the progress is kept; by default on this device.
  final MemeCleanupProgress? progress;

  @override
  State<MemeCleanupPage> createState() => _MemeCleanupPageState();
}

class _MemeCleanupPageState extends State<MemeCleanupPage>
    with SingleTickerProviderStateMixin {
  MemeCleanup? session;
  late final AnimationController _controller;

  /// How far the card is dragged, and from where to where it moves by itself.
  double _drag = 0;
  double _from = 0;
  double _to = 0;
  bool _flying = false;
  double _width = 400;

  /// The summary is open before the last card.
  bool _summary = false;
  bool _saving = false;

  /// The decisions are in the library: nothing is left to remember.
  bool _applied = false;

  late final _progress = widget.progress ?? _deviceProgress;

  MemeLibraryAccess get _access => MemeLibraryAccess.instance;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: QuizmoMotion.base)
      ..addListener(() {
        final done = QuizmoMotion.enter.transform(_controller.value);
        setState(() => _drag = _from + (_to - _from) * done);
      });
    _resume();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Goes on where the last visit stopped, or starts.
  Future<void> _resume() async {
    final library = await _access.load();
    final known = await _progress.load(library);
    if (!mounted) return;
    if (known == null) return _start();
    setState(() => session = known);
    if (known.current == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          context.tr('Weiter bei Vorlage {0} von {1}.', [
            known.position + 1,
            known.queue.length,
          ]),
        ),
      ),
    );
  }

  Future<void> _start({bool all = false}) async {
    final library = await _access.load();
    if (!mounted) return;
    setState(() {
      session = MemeCleanup(memeCleanupQueue(library, all: all), all: all);
      _summary = false;
    });
  }

  /// Changes the clean up and remembers it.
  void _change(void Function(MemeCleanup session) change) {
    final session = this.session!;
    setState(() => change(session));
    _progress.save(session);
  }

  Future<void> _move(double to) async {
    _from = _drag;
    _to = to;
    _flying = true;
    await _controller.forward(from: 0);
    _flying = false;
  }

  Future<void> _decide(MemeCleanupChoice choice) async {
    final session = this.session;
    if (session?.current == null || _flying || _summary) return;
    if (choice != MemeCleanupChoice.later && !QuizmoMotion.reduced(context)) {
      await _move(_width * (choice == MemeCleanupChoice.keep ? 1.4 : -1.4));
      if (!mounted) return;
    }
    _change((session) {
      session.decide(choice);
      _drag = 0;
    });
  }

  void _dragEnd(DragEndDetails details) {
    final speed = details.primaryVelocity ?? 0;
    final far = _drag.abs() > _width * _swipeShare;
    final fast = speed.abs() > _swipeVelocity && speed.sign == _drag.sign;
    if (far || fast) {
      _decide(_drag > 0 ? MemeCleanupChoice.keep : MemeCleanupChoice.remove);
    } else if (QuizmoMotion.reduced(context)) {
      setState(() => _drag = 0);
    } else {
      _move(0);
    }
  }

  void _undo() {
    if (_flying || session == null) return;
    _change((session) {
      session.undo();
      _summary = false;
      _drag = 0;
    });
  }

  /// The template [id] with the boxes of this clean up.
  MemeImage? _template(MemeLibrary library, String id) {
    final image = library.images[id];
    return image == null ? null : session?.edited(image) ?? image;
  }

  Future<void> _edit() async {
    final id = session?.current;
    final library = _access.library.value;
    if (id == null || library == null || _flying || _summary) return;
    final image = _template(library, id);
    if (image == null) return;
    final edited = await Navigator.of(context).push<MemeImage>(
      MaterialPageRoute(
        builder: (_) => MemeLook(child: MemeBoxEditorPage(image: image)),
      ),
    );
    if (edited == null || !mounted) return;
    _change((session) => session.edit(id, edited.boxes, crop: edited.crop));
  }

  Future<void> _apply() async {
    final session = this.session!;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final done = context.tr('Aufgeräumt: {0} gelöscht, {1} geändert.', [
      session.removed.length,
      session.changed.length,
    ]);
    final failed = context.tr('Speichern fehlgeschlagen.');
    setState(() => _saving = true);
    try {
      await _access.update(
        (library) =>
            applyMemeCleanup(library, session, now: DateTime.now().toUtc()),
        quizzes: widget.quizzes,
        followQuizzes: widget.saveQuizzes,
      );
    } on Exception {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
      if (mounted) setState(() => _saving = false);
      return;
    }
    _applied = true;
    _progress.save(null);
    messenger.showSnackBar(SnackBar(content: Text(done)));
    if (mounted) navigator.pop();
  }

  Future<bool> _confirmDiscard(String explanation) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.tr('Aufräumen verwerfen?')),
          content: Text(context.tr(explanation)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.tr('Weiter aufräumen')),
            ),
            FilledButton(
              key: const ValueKey('meme-cleanup-discard'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.tr('Verwerfen')),
            ),
          ],
        ),
      ) ??
      false;

  /// The progress could not be written: leaving loses it.
  Future<void> _leave() async {
    final discard = await _confirmDiscard(
      'Dein Stand konnte nicht gespeichert werden. Wenn du jetzt gehst, sind deine Entscheidungen verloren. Mit „Fertig“ kannst du sie übernehmen.',
    );
    if (discard && mounted) Navigator.of(context).pop();
  }

  Future<void> _restart() async {
    final discard = await _confirmDiscard(
      'Alle Entscheidungen, die du noch nicht übernommen hast, gehen verloren. Danach beginnt das Aufräumen von vorn.',
    );
    if (!discard || !mounted) return;
    _progress.save(null);
    await _start();
  }

  @override
  Widget build(BuildContext context) {
    final session = this.session;
    final library = _access.library.value;
    final showSummary =
        session != null && (_summary || session.current == null);
    return PopScope(
      canPop: !_saving && !(_progress.failed && (session?.hasChanges ?? false)),
      onPopInvokedWithResult: (popped, _) {
        if (!popped) {
          if (!_saving) _leave();
        } else if (!_applied &&
            !_progress.failed &&
            (session?.canUndo ?? false)) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                context.tr(
                  'Dein Stand ist gespeichert. Beim nächsten Mal geht es hier weiter.',
                ),
              ),
            ),
          );
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('Aufräummodus')),
          actions: [
            if (!showSummary && (session?.canUndo ?? false))
              TextButton(
                key: const ValueKey('meme-cleanup-finish'),
                onPressed: () => setState(() => _summary = true),
                child: Text(context.tr('Fertig')),
              ),
            const SizedBox(width: QuizmoSpace.sm),
          ],
        ),
        body: SafeArea(
          child: session == null || library == null || _saving
              ? const Center(child: CircularProgressIndicator())
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: showSummary
                        ? _Summary(
                            session: session,
                            library: library,
                            onApply: _apply,
                            onContinue: session.current == null
                                ? null
                                : () => setState(() => _summary = false),
                            onUndo: session.canUndo ? _undo : null,
                            onRescue: (id) =>
                                _change((session) => session.rescue(id)),
                            onAll: () => _start(all: true),
                            onRestart: _restart,
                          )
                        : _cards(context, session, library),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _cards(
    BuildContext context,
    MemeCleanup session,
    MemeLibrary library,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final id = session.current!;
    final image = _template(library, id);
    final undo = _Action(
      id: 'undo',
      icon: Icons.undo,
      label: context.tr('Rückgängig'),
      onPressed: session.canUndo ? _undo : null,
    );
    final remove = _Action(
      id: 'remove',
      icon: Icons.delete_outline,
      label: context.tr('Löschen'),
      color: scheme.errorContainer,
      onColor: scheme.onErrorContainer,
      large: true,
      onPressed: () => _decide(MemeCleanupChoice.remove),
    );
    final edit = _Action(
      id: 'edit',
      icon: Icons.text_fields,
      label: context.tr('Bearbeiten'),
      onPressed: image == null ? null : _edit,
    );
    final keep = _Action(
      id: 'keep',
      icon: Icons.favorite,
      label: context.tr('Behalten'),
      color: scheme.primary,
      onColor: scheme.onPrimary,
      large: true,
      onPressed: () => _decide(MemeCleanupChoice.keep),
    );
    final later = _Action(
      id: 'later',
      icon: Icons.schedule,
      label: context.tr('Später'),
      onPressed: () => _decide(MemeCleanupChoice.later),
    );
    final cards = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('Vorlage {0} von {1}', [
            session.position + 1,
            session.queue.length,
          ]),
          textAlign: TextAlign.center,
          style: theme.textTheme.labelLarge,
        ),
        const SizedBox(height: QuizmoSpace.xs),
        ExcludeSemantics(
          child: LinearProgressIndicator(
            value: session.position / session.queue.length,
          ),
        ),
        const SizedBox(height: QuizmoSpace.md),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _width = constraints.maxWidth;
              return _stack(session, library, id, image);
            },
          ),
        ),
      ],
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _decide(MemeCleanupChoice.keep),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _decide(MemeCleanupChoice.remove),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            _decide(MemeCleanupChoice.later),
        const SingleActivator(LogicalKeyboardKey.arrowUp): _edit,
        const SingleActivator(LogicalKeyboardKey.backspace): _undo,
      },
      child: Focus(
        autofocus: true,
        child: Padding(
          padding: const EdgeInsets.all(QuizmoSpace.md),
          child: LayoutBuilder(
            // A phone on its side: the buttons stand next to the card, so
            // the picture keeps the height.
            builder: (context, constraints) => constraints.maxHeight < 440
                ? Row(
                    children: [
                      Expanded(child: cards),
                      const SizedBox(width: QuizmoSpace.md),
                      SizedBox(
                        width: 200,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Row(children: [remove, keep]),
                            const SizedBox(height: QuizmoSpace.md),
                            Row(children: [undo, edit, later]),
                          ],
                        ),
                      ),
                    ],
                  )
                : Column(
                    children: [
                      Expanded(child: cards),
                      const SizedBox(height: QuizmoSpace.md),
                      Row(children: [undo, remove, edit, keep, later]),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  /// The card and, while it moves, a still of the one behind it.
  Widget _stack(
    MemeCleanup session,
    MemeLibrary library,
    String id,
    MemeImage? image,
  ) {
    final next = switch (session.next) {
      final next? => _template(library, next),
      null => null,
    };
    final share = (_drag / (_width * _swipeShare)).clamp(-1.0, 1.0);
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        if (next != null && _drag != 0)
          ExcludeSemantics(
            child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(QuizmoSpace.md),
                child: MemeStill(
                  image: next,
                  fit: BoxFit.contain,
                  showVideoBadge: false,
                ),
              ),
            ),
          ),
        GestureDetector(
          onHorizontalDragUpdate: (details) {
            if (!_flying) setState(() => _drag += details.delta.dx);
          },
          onHorizontalDragEnd: (details) {
            if (!_flying) _dragEnd(details);
          },
          onHorizontalDragCancel: () {
            if (!_flying) setState(() => _drag = 0);
          },
          child: Transform.translate(
            offset: Offset(_drag, 0),
            child: Transform.rotate(
              angle: _drag / _width * 0.2,
              child: _TemplateCard(
                key: ValueKey('meme-cleanup-card-$id'),
                id: id,
                image: image,
                library: library,
                edited: session.edits.containsKey(id),
                share: share,
                onProposal: (proposal) => _change(
                  (session) =>
                      session.edit(id, proposal.boxes, crop: proposal.crop),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A round button with its word below; every fifth of the row holds one.
class _Action extends StatelessWidget {
  const _Action({
    required this.id,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color,
    this.onColor,
    this.large = false,
  });

  final String id;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final Color? onColor;
  final bool large;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      children: [
        SizedBox(
          height: 60,
          child: Center(
            child: IconButton.filledTonal(
              key: ValueKey('meme-cleanup-$id'),
              tooltip: label,
              style: IconButton.styleFrom(
                fixedSize: Size.square(large ? 60 : 48),
                backgroundColor: color,
                foregroundColor: onColor,
              ),
              onPressed: onPressed,
              icon: Icon(icon, size: large ? 28 : 22),
            ),
          ),
        ),
        const SizedBox(height: QuizmoSpace.xs),
        // The tooltip names the button for screen readers already.
        ExcludeSemantics(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(label, style: Theme.of(context).textTheme.labelMedium),
          ),
        ),
      ],
    ),
  );
}

/// The template with sample texts in its boxes, and what players said.
class _TemplateCard extends StatelessWidget {
  const _TemplateCard({
    required this.id,
    required this.image,
    required this.library,
    required this.edited,
    required this.share,
    required this.onProposal,
    super.key,
  });

  final String id;
  final MemeImage? image;
  final MemeLibrary library;
  final bool edited;

  /// How close the swipe is to counting: -1 delete, 1 keep.
  final double share;
  final ValueChanged<MemeBoxProposal> onProposal;

  static const _sample = 'Beispieltext';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final image = this.image;
    final feedback = library.feedback[id] ?? const MemeTemplateFeedback();
    final boxes = image?.effectiveBoxes ?? const <MemeTextBox>[];
    final sets = [
      for (final set in library.sortedSets)
        if (set.imageIds.contains(id)) set.name,
    ];
    final proposal = feedback.proposals.firstOrNull;
    final picture = Stack(
      children: [
        Positioned.fill(
          child: Center(
            child: MemeView(
              imageId: id,
              template: image,
              boxes: boxes,
              crop: image?.crop,
              texts: [
                for (final box in boxes) box.defaultText.isEmpty ? _sample : '',
              ],
            ),
          ),
        ),
        if (share != 0)
          Align(
            alignment: share > 0 ? Alignment.topLeft : Alignment.topRight,
            child: Opacity(
              opacity: share.abs(),
              child: _Stamp(keep: share > 0),
            ),
          ),
      ],
    );
    final facts = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          image?.name.isNotEmpty ?? false ? image!.name : context.tr('Vorlage'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium,
        ),
        if (sets.isNotEmpty)
          Text(
            context.tr('In: {0}', [sets.join(', ')]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
        const SizedBox(height: QuizmoSpace.xs),
        // Why it is on (#221).
        Text(
          context.tr(switch (memeCleanupReason(feedback)) {
            MemeCleanupReason.newProposal => 'Neuer Feldvorschlag',
            MemeCleanupReason.mostlyBad => 'Überwiegend schlecht bewertet',
            MemeCleanupReason.oftenRerolled => 'Oft weggerollt',
            MemeCleanupReason.someBad => 'Neue schlechte Bewertungen',
            MemeCleanupReason.neverReviewed => 'Noch nie geprüft',
            MemeCleanupReason.again => 'Schon geprüft',
          }),
          key: const ValueKey('meme-cleanup-reason'),
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
        Wrap(
          spacing: QuizmoSpace.md,
          runSpacing: QuizmoSpace.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (feedback.good + feedback.bad == 0)
              Text(
                context.tr('Noch nicht bewertet'),
                style: theme.textTheme.bodyMedium,
              )
            else ...[
              _Fact(
                icon: Icons.thumb_down_alt_outlined,
                text: context.tr('{0} schlecht', [feedback.bad]),
              ),
              _Fact(
                icon: Icons.thumb_up_alt_outlined,
                text: context.tr('{0} gut', [feedback.good]),
              ),
            ],
            for (final (icon, text) in memePlayFacts(context, feedback))
              _Fact(icon: icon, text: text),
            if (edited)
              _Fact(
                icon: Icons.edit_outlined,
                text: context.tr('Textfelder geändert'),
              )
            else if (proposal != null && image != null)
              TextButton.icon(
                key: const ValueKey('meme-cleanup-proposal'),
                onPressed: () => onProposal(proposal),
                icon: const Icon(Icons.auto_fix_high, size: 18),
                label: Text(
                  context.tr('Feldvorschlag übernehmen ({0}×)', [
                    proposal.count,
                  ]),
                ),
              ),
          ],
        ),
      ],
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.md),
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxHeight < 260
              ? Row(
                  children: [
                    Expanded(flex: 3, child: picture),
                    const SizedBox(width: QuizmoSpace.md),
                    Expanded(
                      flex: 2,
                      child: SingleChildScrollView(child: facts),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: picture),
                    const SizedBox(height: QuizmoSpace.sm),
                    facts,
                  ],
                ),
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 16),
      const SizedBox(width: QuizmoSpace.xs),
      Flexible(child: Text(text)),
    ],
  );
}

/// What letting go of the card does: icon and word, not only a colour.
class _Stamp extends StatelessWidget {
  const _Stamp({required this.keep});

  final bool keep;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = keep ? scheme.onPrimary : scheme.onErrorContainer;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: keep ? scheme.primary : scheme.errorContainer,
        borderRadius: BorderRadius.circular(QuizmoRadius.sm),
      ),
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.sm),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(keep ? Icons.favorite : Icons.delete_outline, color: color),
            const SizedBox(width: QuizmoSpace.xs),
            Text(
              context.tr(keep ? 'Behalten' : 'Löschen'),
              style: TextStyle(color: color, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

/// What applying will do; templates to delete can still be kept.
class _Summary extends StatelessWidget {
  const _Summary({
    required this.session,
    required this.library,
    required this.onApply,
    required this.onContinue,
    required this.onUndo,
    required this.onRescue,
    required this.onAll,
    required this.onRestart,
  });

  final MemeCleanup session;
  final MemeLibrary library;
  final VoidCallback onApply;
  final VoidCallback? onContinue;
  final VoidCallback? onUndo;
  final ValueChanged<String> onRescue;
  final VoidCallback onAll;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    if (session.queue.isEmpty) return _nothing(context);
    final theme = Theme.of(context);
    final removed = [for (final id in session.removed) ?library.images[id]];
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(QuizmoSpace.lg),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.tr('Zusammenfassung'),
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: QuizmoSpace.md),
                _Fact(
                  icon: Icons.favorite,
                  text: context.tr('{0} behalten', [session.kept.length]),
                ),
                const SizedBox(height: QuizmoSpace.xs),
                _Fact(
                  icon: Icons.edit_outlined,
                  text: context.tr('{0} mit neuen Textfeldern', [
                    session.changed.length,
                  ]),
                ),
                const SizedBox(height: QuizmoSpace.xs),
                _Fact(
                  icon: Icons.delete_outline,
                  text: context.tr('{0} löschen', [removed.length]),
                ),
                const SizedBox(height: QuizmoSpace.lg),
                FilledButton(
                  key: const ValueKey('meme-cleanup-apply'),
                  onPressed: session.hasChanges ? onApply : null,
                  child: Text(
                    removed.isEmpty
                        ? context.tr('Übernehmen')
                        : context.tr('Übernehmen und {0} endgültig löschen', [
                            removed.length,
                          ]),
                  ),
                ),
                const SizedBox(height: QuizmoSpace.sm),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: QuizmoSpace.sm,
                  children: [
                    if (onContinue != null)
                      TextButton(
                        key: const ValueKey('meme-cleanup-continue'),
                        onPressed: onContinue,
                        child: Text(context.tr('Weiter aufräumen')),
                      ),
                    if (onUndo != null)
                      TextButton.icon(
                        key: const ValueKey('meme-cleanup-undo-last'),
                        onPressed: onUndo,
                        icon: const Icon(Icons.undo),
                        label: Text(context.tr('Rückgängig')),
                      ),
                    TextButton(
                      key: const ValueKey('meme-cleanup-restart'),
                      onPressed: onRestart,
                      child: Text(context.tr('Von vorn beginnen')),
                    ),
                  ],
                ),
                if (removed.isNotEmpty) ...[
                  const SizedBox(height: QuizmoSpace.md),
                  Text(
                    context.tr(
                      'Diese Vorlagen verschwinden aus allen Sets und aus der Bibliothek. Das lässt sich nicht rückgängig machen.',
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            QuizmoSpace.lg,
            0,
            QuizmoSpace.lg,
            QuizmoSpace.lg,
          ),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 180,
              mainAxisExtent: 180,
              mainAxisSpacing: QuizmoSpace.sm,
              crossAxisSpacing: QuizmoSpace.sm,
            ),
            itemCount: removed.length,
            itemBuilder: (context, index) => Column(
              children: [
                Expanded(
                  child: MemeStill(image: removed[index], fit: BoxFit.contain),
                ),
                TextButton(
                  key: ValueKey('meme-cleanup-rescue-${removed[index].id}'),
                  onPressed: () => onRescue(removed[index].id),
                  child: Text(context.tr('Doch behalten')),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _nothing(BuildContext context) => Padding(
    padding: const EdgeInsets.all(QuizmoSpace.xl),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.check_circle_outline, size: 48),
        const SizedBox(height: QuizmoSpace.md),
        Text(
          context.tr('Alles aufgeräumt.'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: QuizmoSpace.sm),
        Text(
          context.tr(
            'Vorlagen kommen wieder, sobald Spieler sie schlecht bewerten oder neue Felder vorschlagen.',
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: QuizmoSpace.lg),
        if (library.sets.values.any((set) => set.imageIds.isNotEmpty))
          OutlinedButton(
            key: const ValueKey('meme-cleanup-all'),
            onPressed: onAll,
            child: Text(context.tr('Alle noch einmal ansehen')),
          ),
      ],
    ),
  );
}
