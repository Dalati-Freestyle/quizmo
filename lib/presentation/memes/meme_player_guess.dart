part of 'meme_player_view.dart';

/// "Wer war's?" below the rating: the others of this round, and "no idea".
class _AuthorGuess extends StatelessWidget {
  const _AuthorGuess({
    required this.players,
    required this.mine,
    required this.onPick,
  });

  /// Who may have made the meme on stage: everybody but the player.
  final List<Player> players;

  /// The guess so far, empty for "no idea", `null` for none yet.
  final String? mine;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget chip(String id, String label) => ChoiceChip(
      key: ValueKey(id.isEmpty ? 'meme-guess-none' : 'meme-guess-$id'),
      selected: mine == id,
      label: Text(label, overflow: TextOverflow.ellipsis),
      // A guess can be changed, not taken back.
      onSelected: (_) => onPick(id),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.tr("Wer war's?"), style: theme.textTheme.titleMedium),
        const SizedBox(height: QuizmoSpace.xs),
        Wrap(
          key: const ValueKey('meme-guess'),
          spacing: QuizmoSpace.sm,
          runSpacing: QuizmoSpace.xs,
          children: [
            for (final player in players) chip(player.id, player.name),
            chip('', context.tr('Keine Ahnung')),
          ],
        ),
      ],
    );
  }
}

/// How well the player knew the others this round, above the results. Nothing
/// in a round without guesses, or that they did not play.
class _GuessSummary extends StatelessWidget {
  const _GuessSummary({required this.results, required this.playerId});

  final List<MemeResult> results;
  final String? playerId;

  @override
  Widget build(BuildContext context) {
    if (!results.any((result) => result.authorId == playerId)) {
      return const SizedBox.shrink();
    }
    final guesses = [
      for (final result in results)
        if (result.authorId != playerId) ?result.guess,
    ];
    if (guesses.isEmpty) return const SizedBox.shrink();
    final right = guesses.where((guess) => guess.right.contains(playerId));
    final points = right.fold(0, (sum, guess) => sum + guess.points);
    return Padding(
      padding: const EdgeInsets.only(bottom: QuizmoSpace.lg),
      child: _Notice(
        icon: right.isEmpty ? Icons.person_search_outlined : Icons.check_circle,
        tone: right.isEmpty ? _NoticeTone.quiet : _NoticeTone.success,
        textKey: const ValueKey('meme-guess-summary'),
        text: right.isEmpty
            ? context.tr("Wer war's? Diesmal hast du niemanden erkannt.")
            : points == 1
            ? context.tr("Wer war's? {0} von {1} richtig, +1 Punkt.", [
                right.length,
                guesses.length,
              ])
            : points > 0
            ? context.tr("Wer war's? {0} von {1} richtig, +{2} Punkte.", [
                right.length,
                guesses.length,
                points,
              ])
            : context.tr("Wer war's? {0} von {1} richtig.", [
                right.length,
                guesses.length,
              ]),
      ),
    );
  }
}
