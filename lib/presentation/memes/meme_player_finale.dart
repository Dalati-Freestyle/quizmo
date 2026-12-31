part of 'meme_player_view.dart';

/// The finale on the phone (#245): the memes pass by without their authors.
class _FinaleShow extends StatelessWidget {
  const _FinaleShow({required this.state});
  final PlayerSessionState state;

  @override
  Widget build(BuildContext context) {
    final meme = state.game!.meme!;
    final result = meme.finaleMemeOnStage;
    if (result == null) return const SizedBox.shrink();
    final step = meme.finale!.step;
    final own = result.authorId == state.playerId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The TV view next to it has the clock and the meme.
        if (!StageBeside.of(context)) ...[
          _Deadline(meme: meme),
          _Stage(
            child: MemeEntrance(
              trigger: step,
              child: MemeFrame(
                seed: step,
                highlight: own,
                child: MemeView.entry(
                  result.entry,
                  meme.templates[result.entry.imageId],
                  boxes: result.boxes,
                ),
              ),
            ),
          ),
          const SizedBox(height: QuizmoSpace.lg),
        ],
        _Notice(
          icon: own ? Icons.person_outline : Icons.visibility_outlined,
          tone: own ? _NoticeTone.stage : _NoticeTone.quiet,
          text: own
              ? context.tr('Das ist dein Meme.')
              : context.tr('Merk dir deinen Favoriten, gleich wird gewählt.'),
          textKey: ValueKey(own ? 'meme-own' : 'meme-finale-watch'),
        ),
      ],
    );
  }
}

/// All memes of the finale below each other; one of them is the favourite.
class _FinaleVote extends StatefulWidget {
  const _FinaleVote({required this.state});
  final PlayerSessionState state;

  @override
  State<_FinaleVote> createState() => _FinaleVoteState();
}

class _FinaleVoteState extends State<_FinaleVote> {
  /// The choice sent, until the host confirms it: it shows at once.
  String? _pending;

  @override
  void didUpdateWidget(_FinaleVote old) {
    super.didUpdateWidget(old);
    final memes = widget.state.game?.meme?.finale?.memes ?? const [];
    // Arrived, or the host removed the author meanwhile.
    if (_confirmed == _pending ||
        !memes.any((meme) => meme.authorId == _pending)) {
      _pending = null;
    }
  }

  String? get _confirmed =>
      widget.state.game?.meme?.finale?.votes[widget.state.playerId];

  void _pick(String author) {
    // While a vote is on its way a second press sends it again.
    if (_pending == null && author == _confirmed) return;
    setState(() => _pending = author);
    context.read<PlayerSessionCubit>().meme(MemeFinaleVoteAction(author));
  }

  /// Room for two memes side by side.
  static const double _twoColumns = 560;

  /// Height of a picture: the next meme already shows on a phone.
  static const double _pictureHeight = 260;

  @override
  Widget build(BuildContext context) {
    final meme = widget.state.game!.meme!;
    final confirmed = _confirmed;
    final mine = _pending ?? confirmed;
    final memes = meme.finaleMemes;
    final beside = StageBeside.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!beside) _Deadline(meme: meme),
        // Always in the same place, so nothing jumps under the finger when
        // the vote arrives.
        Semantics(
          liveRegion: true,
          child: _Notice(
            icon: meme.votesComplete
                ? Icons.done_all
                : confirmed != null
                ? Icons.check_circle
                : Icons.how_to_vote_outlined,
            tone: meme.votesComplete
                ? _NoticeTone.quiet
                : confirmed != null
                ? _NoticeTone.success
                : _NoticeTone.stage,
            text: meme.votesComplete
                ? context.tr('Gleich kommt das Meme des Abends.')
                : _pending != null
                ? context.tr('Deine Stimme wird gesendet …')
                : confirmed != null
                ? context.tr(
                    'Deine Stimme ist angekommen. Du kannst sie noch ändern.',
                  )
                : context.tr(
                    'Du hast eine Stimme. Dein eigenes Meme kannst du nicht wählen.',
                  ),
            textKey: const ValueKey('meme-finale-status'),
          ),
        ),
        const SizedBox(height: QuizmoSpace.lg),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = QuizmoSpace.md;
            final width = constraints.maxWidth >= _twoColumns
                ? (constraints.maxWidth - gap) / 2
                : constraints.maxWidth;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final (index, result) in memes.indexed)
                  SizedBox(
                    width: width,
                    child: _card(
                      context,
                      number: index + 1,
                      result: result,
                      picked: result.authorId == mine,
                      // The stage shows them with their numbers, unless there
                      // are too many for it.
                      pictures:
                          !beside || memes.length > TvMemeStage.maxFinaleMemes,
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _card(
    BuildContext context, {
    required int number,
    required MemeResult result,
    required bool picked,
    required bool pictures,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final own = result.authorId == widget.state.playerId;
    final button = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size.fromHeight(52)),
    );
    void pick() => _pick(result.authorId);
    return Card(
      color: scheme.surfaceContainerLow,
      shape: picked
          ? switch (theme.cardTheme.shape) {
              final RoundedRectangleBorder shape => shape,
              _ => RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(QuizmoRadius.md),
              ),
            }.copyWith(side: BorderSide(color: scheme.primary, width: 2))
          : null,
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The picture can be tapped too; screen readers and keyboards
            // use the button below it.
            if (pictures) ...[
              GestureDetector(
                excludeFromSemantics: true,
                onTap: own ? null : pick,
                child: SizedBox(
                  height: _pictureHeight,
                  // Only the pictures on the screen are held and animated.
                  child: NearScreen(
                    builder: (_) => Center(
                      child: MemeFrame(
                        radius: QuizmoRadius.sm,
                        seed: number,
                        child: MemeView.entry(
                          result.entry,
                          widget.state.game!.meme!.templates[result
                              .entry
                              .imageId],
                          boxes: result.boxes,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: QuizmoSpace.md),
            ],
            if (own)
              SizedBox(
                height: 52,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ExcludeSemantics(
                      child: Icon(
                        Icons.person_outline,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: QuizmoSpace.sm),
                    Flexible(
                      child: Text(
                        context.tr('Meme {0} ist deins', [number]),
                        key: const ValueKey('meme-finale-own'),
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
              )
            else
              // The label says which one is picked, for the eyes and for screen
              // readers.
              picked
                  ? FilledButton.icon(
                      key: ValueKey('meme-finale-vote-$number'),
                      style: button,
                      onPressed: pick,
                      icon: const Icon(Icons.check),
                      label: Text(
                        context.tr('Meme {0} ist dein Favorit', [number]),
                      ),
                    )
                  : OutlinedButton.icon(
                      key: ValueKey('meme-finale-vote-$number'),
                      style: button,
                      onPressed: pick,
                      icon: const Icon(Icons.how_to_vote_outlined),
                      label: Text(context.tr('Meme {0} wählen', [number])),
                    ),
          ],
        ),
      ),
    );
  }
}
