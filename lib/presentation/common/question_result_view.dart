import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';

import '../../core/engine/answer_evaluation.dart';
import '../../core/engine/geo.dart';
import '../../core/models/models.dart';
import 'revealed_solution.dart';
import 'snowflake_result_view.dart';

class QuestionResultView extends StatelessWidget {
  const QuestionResultView({
    required this.question,
    required this.game,
    this.host = false,
    this.tv = false,
    this.highlightPlayerId,
    super.key,
  });
  final Question question;
  final GameState game;
  final bool host;

  /// The player whose own answer stands out in the list (player devices).
  final String? highlightPlayerId;

  /// On the TV the instruction replaces the kind, and lists are mixed so
  /// that they never look like the solution.
  final bool tv;
  @override
  Widget build(BuildContext context) {
    final revealed =
        game.round.status == RoundStatus.revealed &&
        (host || !game.resultsHidden);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!tv)
          Text(
            context.tr(question.kindLabel),
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
        if (question.requiresManualGrading && !host && !revealed && !tv)
          Text(
            context.tr('Der Spielleiter bewertet die Antworten.'),
            style: const TextStyle(fontSize: 22),
          ),
        if (question case MultipleChoiceQuestion(
          :final options,
          :final solutionOptionIds,
        ))
          for (final option in options)
            Text(
              '${revealed && solutionOptionIds.contains(option.id) ? '✓ ' : '• '}${option.label}',
              style: const TextStyle(fontSize: 24),
            ),
        // Once the solution is there the mixed lists only take its room.
        if (question case final OrderingQuestion ordering when !tv || !revealed)
          for (final item in ordering.displayItems)
            Text('• ${item.label}', style: const TextStyle(fontSize: 24)),
        if (question case final MatchingQuestion matching when !tv || !revealed)
          if (tv)
            Row(
              key: const ValueKey('tv-matching-lists'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (side, items) in [
                  ('a', matching.displayLeftItems),
                  ('b', matching.displayRightItems),
                ]) ...[
                  if (side == 'b') const SizedBox(width: 32),
                  Expanded(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final item in items)
                              Text(
                                '• ${item.label}',
                                style: const TextStyle(fontSize: 24),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            )
          else
            for (final (i, left) in matching.displayLeftItems.indexed)
              Text(
                '${left.label}    |    ${i < matching.rightItems.length ? matching.displayRightItems[i].label : ''}',
                style: const TextStyle(fontSize: 24),
              ),
        if ((host || revealed) && game.round.snowflake != null) ...[
          const SizedBox(height: 12),
          SnowflakeResultView(game: game, maxGroups: host ? 50 : 8),
        ] else if (host || revealed) ...[
          const SizedBox(height: 12),
          // The solution stands apart from the answers (#56).
          RevealedSolution(
            label: solutionText(context, question),
            fontSize: 26,
          ),
          if (game.round.answers.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              context.tr('Antworten'),
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
            ),
            const Divider(height: 8),
          ],
          for (final answer in _ownFirst(
            game.round.answers.values,
          ).take(host ? 50 : 8))
            RevealedAnswerRow(
              name: game.players[answer.playerId]?.name ?? answer.playerId,
              answer: answerLabel(answer, question, context: context),
              // Verdicts are public only with the reveal.
              verdict: revealed
                  ? AnswerVerdict.of(game.round.accuracyFor(answer))
                  : null,
              own: answer.playerId == highlightPlayerId,
            ),
        ],
        if (answerProgressText(context, game) case final progress
            when progress.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(progress, style: const TextStyle(fontSize: 22)),
        ],
      ],
    );
  }
}

extension on QuestionResultView {
  /// The own answer first, so it is never cut off by the row limit.
  Iterable<AnswerSubmission> _ownFirst(Iterable<AnswerSubmission> answers) => [
    ...answers.where((a) => a.playerId == highlightPlayerId),
    ...answers.where((a) => a.playerId != highlightPlayerId),
  ];
}

/// "3 / 5 Antworten", or "3 / 3 Teams" when every team counts as one
/// answer; [sentence] gives "3 von 3 Teams haben geantwortet". Empty while
/// the teams still place their stakes: nobody can answer yet.
String answerProgressText(
  BuildContext context,
  GameState game, {
  bool sentence = false,
}) {
  if (game.poker?.betting ?? false) return '';
  final (:answered, :expected, :teams) = game.answerProgress;
  // Hidden stakes also hide who sits this question out, so a guest cannot
  // know how many answers are expected.
  if (game.poker case final poker?
      when poker.placedTeamIds.any((id) => !poker.wagers.containsKey(id))) {
    return answered == 1
        ? context.tr('1 Antwort')
        : context.tr('{0} Antworten', [answered]);
  }
  return context.tr(
    switch ((sentence, teams)) {
      (false, false) => "{0} / {1} Antworten",
      (false, true) => "{0} / {1} Teams",
      (true, false) => "{0} of {1} answered",
      (true, true) => "{0} von {1} Teams haben geantwortet",
    },
    [answered, expected],
  );
}

/// "C · Indonesien" for the option [optionId] of [question]: letter and
/// text, as on the TV; never the internal ID while the option exists.
String choiceLabel(MultipleChoiceQuestion question, String optionId) {
  final index = question.options.indexWhere((o) => o.id == optionId);
  return index < 0
      ? optionId
      : '${String.fromCharCode(0x41 + index)} · ${question.options[index].label}';
}

String _decimals(BuildContext? context, String text) =>
    context?.decimals(text) ?? text;

/// The solution of [question] in the language of the app.
String solutionText(BuildContext context, Question question) =>
    switch (question) {
      TrueFalseQuestion() => context.tr(question.solutionLabel),
      EstimationQuestion() => context.decimals(question.solutionLabel),
      _ => question.solutionLabel,
    };

String answerLabel(
  AnswerSubmission answer,
  Question question, {
  BuildContext? context,
}) => switch (answer) {
  ShortAnswer(:final text) => text,
  EstimationAnswer(:final value) =>
    question is EstimationQuestion
        ? _decimals(
            context,
            [
              question.valueLabel(value),
              // Only known after the reveal, like the distance on a map.
              ?question.deviationLabel(value),
            ].join(' · '),
          )
        : _decimals(context, formatNumber(value)),
  LocationAnswer(:final latitude, :final longitude) => [
    GeoPoint(latitude, longitude).label,
    if (question case final LocationQuestion location)
      if (location.distanceOf(answer) case final km?)
        _decimals(context, formatDistance(km)),
  ].join(' · '),
  CreativeAnswer(:final assetId, :final text) =>
    text.isNotEmpty
        ? text
        : assetId == null
        ? ''
        : (context?.tr('Bild') ?? 'Bild'),
  ImagePinAnswer(:final x, :final y) => [
    pinSpotLabel(x, y),
    if (question case final ImagePinQuestion pin)
      if (pin.distanceOf(answer) case final distance?)
        distance <= 0
            ? (context?.tr('Treffer') ?? 'Treffer')
            : (context?.tr('{0} % daneben', [(distance * 100).round()]) ??
                  '${(distance * 100).round()} %'),
  ].join(' · '),
  TrueFalseAnswer(:final value) =>
    value
        ? (context?.tr("Wahr") ?? 'Wahr')
        : (context?.tr("Falsch") ?? 'Falsch'),
  OrderingAnswer(:final itemIds) =>
    question is OrderingQuestion
        ? itemIds
              .map(
                (id) =>
                    question.items
                        .where((i) => i.id == id)
                        .firstOrNull
                        ?.label ??
                    id,
              )
              .join(' → ')
        : itemIds.join(', '),
  MatchingAnswer(:final pairs) =>
    question is MatchingQuestion
        ? pairs.entries
              .map(
                (e) =>
                    '${question.leftItems.where((i) => i.id == e.key).firstOrNull?.label ?? e.key} → ${question.rightItems.where((i) => i.id == e.value).firstOrNull?.label ?? e.value}',
              )
              .join(', ')
        : pairs.toString(),
  MultipleChoiceAnswer(:final selectedOptionIds) =>
    selectedOptionIds
        .map(
          (id) => question is MultipleChoiceQuestion
              ? choiceLabel(question, id)
              : id,
        )
        .join(', '),
  BuzzerPress() => context?.tr("Buzzer") ?? 'Buzzer',
  VerbalAnswer() =>
    context?.tr("Mündlich beantwortet") ?? 'Mündlich beantwortet',
};
