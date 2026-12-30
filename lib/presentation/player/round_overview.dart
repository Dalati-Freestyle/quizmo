/// What the TV tells the whole room about the question on stage, on the
/// player's own device (#144): for guests without a TV in sight.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../common/adaptive_layout.dart';
import '../common/question_result_view.dart';
import '../common/quizmo_theme.dart';
import '../common/revealed_solution.dart';
import '../common/scoreboard_view.dart';
import '../l10n/app_localizations.dart';

/// How many answered while the question is open; after the reveal who scored,
/// what the others answered and the standings.
///
/// It only renders the guest snapshot, so it never knows more than the TV, and
/// it stands below everything a player touches: whatever changes here moves no
/// control under a finger.
class PlayerRoundOverview extends StatelessWidget {
  /// Creates the overview of the round on stage.
  const PlayerRoundOverview({
    required this.game,
    required this.playerId,
    this.showStandings = true,
    super.key,
  });

  /// The guest snapshot.
  final GameState game;

  /// The player holding this device.
  final String? playerId;

  /// `false` where the page shows the standings anyway (wide windows).
  final bool showStandings;

  /// Rows of a list at most; a phone is no big screen.
  static const _maxAnswers = 8;
  static const _maxStandings = 5;

  /// Whether [game] has something to tell after the reveal.
  static bool isRevealed(GameState game) =>
      game.round.status == RoundStatus.revealed && !game.resultsHidden;

  @override
  Widget build(BuildContext context) {
    final question = game.round.question;
    if (question == null) return const SizedBox.shrink();
    return isRevealed(game)
        ? _result(context, question)
        : _progress(context, question);
  }

  Widget _progress(BuildContext context, Question question) {
    final round = game.round;
    // Nobody types in a buzzer or verbal round, and a vote counts votes.
    if (!question.answeredByEveryone || round.verbal || round.voting) {
      return const SizedBox.shrink();
    }
    final text = answerProgressText(context, game, sentence: true);
    if (text.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Padding(
      key: const ValueKey('round-progress'),
      padding: const EdgeInsets.only(top: QuizmoSpace.lg),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.how_to_vote_outlined, size: 18, color: color),
          const SizedBox(width: QuizmoSpace.sm),
          Flexible(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _result(BuildContext context, Question question) {
    final points = _points();
    final answers = _listsAnswers(question)
        ? _ownFirst(game.round.answers.values)
        : const <AnswerSubmission>[];
    return Column(
      key: const ValueKey('round-overview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (points.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: QuizmoSpace.lg),
            child: Wrap(
              key: const ValueKey('round-points'),
              alignment: WrapAlignment.center,
              spacing: QuizmoSpace.sm,
              runSpacing: QuizmoSpace.sm,
              children: [
                for (final (:name, :points) in points)
                  _PointsPill(name: name, points: points),
              ],
            ),
          ),
        if (answers.isNotEmpty) ...[
          const SizedBox(height: QuizmoSpace.lg),
          PanelCard(
            title: context.tr('Antworten'),
            icon: Icons.forum_outlined,
            child: Column(
              key: const ValueKey('round-answers'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final answer in answers.take(_maxAnswers))
                  RevealedAnswerRow(
                    name: _nameOf(answer.playerId),
                    answer: answerLabel(answer, question, context: context),
                    verdict: AnswerVerdict.of(game.round.accuracyFor(answer)),
                    own: _isOwn(answer.playerId),
                    fontSize: 16,
                  ),
                if (answers.length > _maxAnswers)
                  Padding(
                    padding: const EdgeInsets.only(top: QuizmoSpace.xs),
                    child: Text(
                      context.tr('+{0} more', [answers.length - _maxAnswers]),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (showStandings) ...[
          const SizedBox(height: QuizmoSpace.lg),
          PanelCard(
            title: game.poker == null
                ? context.tr('Standings')
                : context.tr('Pokerchips'),
            icon: Icons.leaderboard_outlined,
            child: ScoreboardView(
              key: const ValueKey('round-standings'),
              game: game,
              highlightPlayerId: playerId,
              maxEntries: _maxStandings,
              compact: true,
            ),
          ),
        ],
      ],
    );
  }

  /// Whether the answers still need a list: the other kinds show everybody in
  /// their own result view above. A new kind has to decide here.
  bool _listsAnswers(Question question) =>
      game.round.snowflake == null &&
      switch (question) {
        MultipleChoiceQuestion() ||
        TrueFalseQuestion() ||
        ShortAnswerQuestion() ||
        EstimationQuestion() ||
        OrderingQuestion() ||
        MatchingQuestion() => true,
        LocationQuestion() ||
        ImagePinQuestion() ||
        CreativeQuestion() ||
        BuzzerQuestion() => false,
      };

  /// Who gained or lost points with this question, the most first.
  List<({String name, int points})> _points() {
    final booked = game.scores.pointsByPlayer(game.round.question!.id);
    return [
      for (final MapEntry(key: id, value: points)
          in (booked.entries.toList()
                ..sort((a, b) => b.value.compareTo(a.value)))
              .take(6))
        if (game.players.containsKey(id)) (name: _nameOf(id), points: points),
    ];
  }

  /// The team where the team answers as one, otherwise the player.
  String _nameOf(String id) {
    final player = game.players[id];
    final team = game.teams[player?.teamId];
    return team != null && game.sharesTeamAnswers
        ? team.name
        : player?.name ?? id;
  }

  bool _isOwn(String id) {
    if (id == playerId) return true;
    final team = game.players[playerId]?.teamId;
    return team != null &&
        game.sharesTeamAnswers &&
        game.players[id]?.teamId == team;
  }

  /// The own answer first, so the limit never cuts it off.
  List<AnswerSubmission> _ownFirst(Iterable<AnswerSubmission> answers) => [
    ...answers.where((answer) => _isOwn(answer.playerId)),
    ...answers.where((answer) => !_isOwn(answer.playerId)),
  ];
}

/// "+10 Ada", as on the TV: the sign says it, not only the colour.
class _PointsPill extends StatelessWidget {
  const _PointsPill({required this.name, required this.points});

  final String name;
  final int points;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = QuizmoColors.of(context);
    final (fill, foreground) = points > 0
        ? (colors.successContainer, colors.onSuccessContainer)
        : (scheme.errorContainer, scheme.onErrorContainer);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(QuizmoRadius.pill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: QuizmoSpace.md,
          vertical: QuizmoSpace.xs,
        ),
        child: Text(
          '${points > 0 ? '+' : ''}$points  $name',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: foreground,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}
