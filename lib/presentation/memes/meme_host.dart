/// The host side of a Meme-Party (#116): choosing the sets when hosting,
/// the round controls, the rating points and the readiness of the devices.
library;

import 'package:flutter/material.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../common/adaptive_layout.dart';
import '../l10n/app_localizations.dart';
import '../quizmaster/autopilot_panel.dart';
import 'meme_library_access.dart';
import 'meme_library_ui.dart';
import 'meme_set_picker.dart';
import 'meme_view.dart';

/// The lobby state of [quiz] with the templates of [library]; `null` for
/// other formats.
MemeState? memeStateFor(Quiz quiz, MemeLibrary library) {
  if (quiz.format case final MemeFormat format) {
    return MemeState.start(format, [
      for (final ref in format.sets)
        if (library.sets[ref.id] case final set?) ...library.imagesOf(set),
    ]);
  }
  return null;
}

/// Before hosting a Meme-Party: the host confirms or changes the sets (all
/// must be on this device in the chosen version) and gets the quiz to host,
/// or `null` when cancelled. Other quizzes come back unchanged.
Future<Quiz?> prepareMemeHosting(
  BuildContext context,
  Quiz quiz, {
  List<Quiz> quizzes = const [],
  SaveQuizzes? saveQuizzes,
}) async {
  if (quiz.format is! MemeFormat) return quiz;
  await MemeLibraryAccess.instance.load();
  if (!context.mounted) return null;
  return showDialog<Quiz>(
    context: context,
    builder: (_) =>
        _PrepareDialog(quiz: quiz, quizzes: quizzes, saveQuizzes: saveQuizzes),
  );
}

class _PrepareDialog extends StatefulWidget {
  const _PrepareDialog({
    required this.quiz,
    required this.quizzes,
    required this.saveQuizzes,
  });

  final Quiz quiz;
  final List<Quiz> quizzes;
  final SaveQuizzes? saveQuizzes;

  @override
  State<_PrepareDialog> createState() => _PrepareDialogState();
}

class _PrepareDialogState extends State<_PrepareDialog> {
  late MemeFormat format = widget.quiz.format as MemeFormat;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<MemeLibrary?>(
    valueListenable: MemeLibraryAccess.instance.library,
    builder: (context, library, _) {
      final missing = library?.missing(format.sets) ?? format.sets;
      final ready = format.sets.isNotEmpty && missing.isEmpty;
      return AlertDialog(
        title: Text(context.tr('Meme-Party hosten')),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.tr(
                    'Gespielt werden diese Meme-Sets. Alle Geräte brauchen sie in genau dieser Version; die Bilder werden nicht übers Netz geschickt.',
                  ),
                ),
                const SizedBox(height: 8),
                MemeSetPicker(
                  selected: format.sets,
                  onChanged: (sets) =>
                      setState(() => format = format.copyWith(sets: sets)),
                ),
                if (missing.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const ValueKey('meme-prepare-import'),
                    onPressed: () => importMemeFiles(
                      context,
                      quizzes: widget.quizzes,
                      saveQuizzes: widget.saveQuizzes,
                    ),
                    icon: const Icon(Icons.file_open_outlined),
                    label: Text(context.tr('Fehlende Sets importieren (ZIP)')),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.tr('Cancel')),
          ),
          FilledButton(
            key: const ValueKey('meme-prepare-host'),
            onPressed: ready
                ? () =>
                      Navigator.of(context)
                          .pop(widget.quiz.copyWith(format: format))
                : null,
            child: Text(context.tr('Hosten')),
          ),
        ],
      );
    },
  );
}

/// Round controls of the host (live round section).
class MemeHostPanel extends StatelessWidget {
  /// Creates the panel.
  const MemeHostPanel({required this.game, required this.engine, super.key});

  final GameState game;
  final QuizEngineBloc engine;

  @override
  Widget build(BuildContext context) {
    final meme = game.meme!;
    final name = {for (final p in game.players.values) p.id: p.name};
    final waiting = [
      for (final id in meme.assignments.keys)
        if (switch (meme.phase) {
          MemePhase.writing => !meme.entries.containsKey(id),
          MemePhase.voting =>
            id != meme.currentAuthorId &&
                !(meme.votes[meme.currentAuthorId]?.containsKey(id) ?? false),
          _ => false,
        })
          name[id] ?? id,
    ];
    return PanelCard(
      key: const ValueKey('meme-host-panel'),
      title: context.tr('Meme-Party · Runde {0} von {1}', [
        meme.round,
        meme.rounds,
      ]),
      icon: Icons.mood,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(memePhaseText(context, meme)),
          if (meme.deadlineMicros != null)
            _Countdown(deadline: meme.deadlineMicros!, engine: engine),
          if (waiting.isNotEmpty)
            Text(context.tr('Es fehlen noch: {0}', [waiting.join(', ')])),
          const SizedBox(height: 8),
          if (meme.phase == MemePhase.voting)
            if (meme.currentEntry case final entry?)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: MemeView.entry(entry, meme.templates[entry.imageId]),
              ),
          if (meme.phase == MemePhase.roundResult ||
              meme.phase == MemePhase.finished)
            MemeResultsList(results: meme.results, game: game),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (meme.phase == MemePhase.lobby ||
                  meme.phase == MemePhase.roundResult)
                FilledButton.icon(
                  key: const ValueKey('meme-start-round'),
                  onPressed: () => engine.add(const StartMemeRoundEvent()),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(
                    meme.round >= meme.rounds
                        ? context.tr('Meme-Party beenden')
                        : context.tr('Runde {0} starten', [meme.round + 1]),
                  ),
                ),
              if (meme.phase == MemePhase.writing)
                OutlinedButton.icon(
                  key: const ValueKey('meme-close-writing'),
                  onPressed: () => engine.add(const CloseMemeWritingEvent()),
                  icon: const Icon(Icons.how_to_vote_outlined),
                  label: Text(
                    context.tr('Abgabe schließen, Bewertung starten'),
                  ),
                ),
              if (meme.phase == MemePhase.voting)
                OutlinedButton.icon(
                  key: const ValueKey('meme-next'),
                  onPressed: () =>
                      engine.add(NextMemeEvent(votingIndex: meme.votingIndex)),
                  icon: const Icon(Icons.skip_next),
                  label: Text(context.tr('Nächstes Meme')),
                ),
            ],
          ),
          // Starts the next round on its own (#103).
          if (game.isStarted) AutopilotPanel(engine: engine),
        ],
      ),
    );
  }
}

class _Countdown extends StatelessWidget {
  const _Countdown({required this.deadline, required this.engine});
  final int deadline;
  final QuizEngineBloc engine;
  @override
  Widget build(BuildContext context) => StreamBuilder<int>(
    stream: Stream.periodic(const Duration(milliseconds: 500), (i) => i),
    builder: (context, _) {
      final seconds = ((deadline - engine.hostNowMicros) / 1000000).ceil();
      return Text(
        context.tr('Noch {0} s', [seconds < 0 ? 0 : seconds]),
        style: Theme.of(context).textTheme.titleMedium,
      );
    },
  );
}

/// A sentence on what happens now, for host, players and TV.
String memePhaseText(
  BuildContext context,
  MemeState meme,
) => switch (meme.phase) {
  MemePhase.lobby => context.tr('Gleich geht es los: Meme-Party!'),
  MemePhase.writing => context.tr(
    'Beschriftet eure Vorlage: {0} von {1} abgegeben.',
    [
      meme.entries.length,
      meme.assignments.isEmpty ? meme.entries.length : meme.assignments.length,
    ],
  ),
  MemePhase.voting => context.tr('Bewertet Meme {0} von {1}.', [
    meme.votingIndex + 1,
    meme.votingOrder.length,
  ]),
  MemePhase.roundResult => context.tr('Ergebnis der Runde {0}.', [meme.round]),
  MemePhase.finished => context.tr('Die Meme-Party ist zu Ende.'),
};

/// Rating points, time limits and readiness (questions section).
class MemeHostSettings extends StatelessWidget {
  /// Creates the settings.
  const MemeHostSettings({required this.game, required this.engine, super.key});

  final GameState game;
  final QuizEngineBloc engine;

  @override
  Widget build(BuildContext context) {
    final meme = game.meme!;
    final scoring = meme.scoring;
    Widget number(
      String key,
      String label,
      num value,
      MemeScoring Function(num) change, {
      bool decimal = false,
    }) => SizedBox(
      width: 150,
      child: TextFormField(
        key: ValueKey('meme-scoring-$key-$value'),
        initialValue: '$value',
        keyboardType: TextInputType.numberWithOptions(
          signed: true,
          decimal: decimal,
        ),
        decoration: InputDecoration(labelText: label),
        onFieldSubmitted: (text) {
          final parsed = decimal
              ? double.tryParse(text.replaceAll(',', '.'))
              : int.tryParse(text.trim());
          if (parsed == null) return;
          engine.add(SetMemeScoringEvent(change(parsed)));
        },
      ),
    );
    MemeScoring copy({
      int? like,
      int? neutral,
      int? dislike,
      double? multiplier,
      int? malus,
    }) => MemeScoring(
      like: like ?? scoring.like,
      neutral: neutral ?? scoring.neutral,
      dislike: dislike ?? scoring.dislike,
      multiplier: multiplier ?? scoring.multiplier,
      buddyMalusPercent: malus ?? scoring.buddyMalusPercent,
    );
    final players = game.orderedPlayerIds;
    return PanelCard(
      key: const ValueKey('meme-host-settings'),
      title: context.tr('Meme-Party: Punkte und Geräte'),
      icon: Icons.tune,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(
              'Punkte eines Memes = Bewertungspunkte × (1 + Multiplikator × Zustimmung). Zustimmung = (Likes + 2 × Buddys − Dislikes) / mögliche Bewerter. Wer nicht alles bewertet, bekommt anteilig; ohne Meme Buddy gibt es den Abzug.',
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              number(
                'like',
                context.tr('Like'),
                scoring.like,
                (v) => copy(like: v.toInt()),
              ),
              number(
                'neutral',
                context.tr('Neutral'),
                scoring.neutral,
                (v) => copy(neutral: v.toInt()),
              ),
              number(
                'dislike',
                context.tr('Dislike'),
                scoring.dislike,
                (v) => copy(dislike: v.toInt()),
              ),
              number(
                'multiplier',
                context.tr('Multiplikator'),
                scoring.multiplier,
                (v) => copy(multiplier: v.toDouble()),
                decimal: true,
              ),
              number(
                'malus',
                context.tr('Ohne Buddy: Abzug in %'),
                scoring.buddyMalusPercent,
                (v) => copy(malus: v.toInt()),
              ),
            ],
          ),
          SwitchListTile(
            key: const ValueKey('meme-no-time-limits'),
            contentPadding: EdgeInsets.zero,
            value: meme.noTimeLimits,
            onChanged: (value) => engine.add(SetMemeNoTimeLimitsEvent(value)),
            title: Text(context.tr('Ohne Zeitlimits')),
            subtitle: Text(
              context.tr(
                'Es geht erst weiter, wenn alle abgegeben bzw. alle bewertet haben (oder du weiterschaltest).',
              ),
            ),
          ),
          const Divider(),
          Text(
            context.tr('Geräte'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (players.isEmpty) Text(context.tr('Noch niemand beigetreten.')),
          for (final id in players)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                meme.missingSets[id]?.isNotEmpty ?? false
                    ? Icons.error_outline
                    : Icons.check_circle_outline,
              ),
              title: Text(game.players[id]?.name ?? id),
              subtitle: Text(switch (meme.missingSets[id]) {
                final missing? when missing.isNotEmpty => context.tr(
                  'Fehlt: {0}',
                  [
                    [
                      for (final setId in missing)
                        meme.sets
                                .where((ref) => ref.id == setId)
                                .firstOrNull
                                ?.name ??
                            setId,
                    ].join(', '),
                  ],
                ),
                null => context.tr('Noch keine Rückmeldung'),
                _ => context.tr('Bereit'),
              }),
            ),
        ],
      ),
    );
  }
}

/// The memes of a round with authors, ratings and points.
class MemeResultsList extends StatelessWidget {
  /// Creates the list.
  const MemeResultsList({
    required this.results,
    required this.game,
    this.maxMemeHeight = 260,
    super.key,
  });

  final List<MemeResult> results;
  final GameState game;
  final double maxMemeHeight;

  @override
  Widget build(BuildContext context) {
    final meme = game.meme;
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final (index, result) in results.indexed)
          SizedBox(
            width: 280,
            child: Card(
              key: ValueKey('meme-result-${result.authorId}'),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxMemeHeight),
                      child: MemeView.entry(
                        result.entry,
                        meme?.templates[result.entry.imageId],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${index + 1}. ${game.players[result.authorId]?.name ?? result.authorId}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(memeTallyText(context, result)),
                    Text(
                      context.tr('{0} Punkte', [result.points]),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (!result.gaveBuddy || result.ratedShare < 1)
                      Text(
                        [
                          if (result.ratedShare < 1)
                            context.tr('{0} % bewertet', [
                              (result.ratedShare * 100).round(),
                            ]),
                          if (!result.gaveBuddy)
                            context.tr('kein Meme Buddy vergeben'),
                        ].join(' · '),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// "👍 3 · 😐 1 · 👎 0 · ⭐ 1" with words for screen readers.
String memeTallyText(BuildContext context, MemeResult result) => context.tr(
  'Likes: {0} · Neutral: {1} · Dislikes: {2} · Meme Buddys: {3}',
  [result.likes, result.neutrals, result.dislikes, result.buddies],
);
