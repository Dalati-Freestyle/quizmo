/// The host side of a Meme-Party (#116): choosing the sets when hosting,
/// the round controls, the rating points and the readiness of the devices.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../../core/net/meme_server_store.dart';
import '../common/commit_field.dart';
import '../common/adaptive_layout.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../quizmaster/autopilot_panel.dart';
import 'meme_download_links.dart';
import 'meme_library_access.dart';
import 'meme_library_ui.dart';
import 'meme_look.dart';
import 'meme_render.dart';
import 'meme_server_access.dart';
import 'meme_set_picker.dart';
import 'meme_set_shares.dart';
import 'meme_template_review.dart';
import 'meme_view.dart';
import 'server_library/server_library.dart';

/// The lobby state of [quiz] with the templates of [library] and of the
/// server sets loaded for it ([serverSets] by set id, by default the ones
/// [MemeServerAccess] loaded when hosting or the preview started); `null`
/// for other formats.
///
/// Whether a set of the quiz is a server set is decided here, at host time
/// ([memeSetPlaysFromServer]); the quiz file stores no such mark.
MemeState? memeStateFor(
  Quiz quiz,
  MemeLibrary library, {
  Map<String, MemeServerSet>? serverSets,
}) {
  if (quiz.format case final MemeFormat format) {
    return memePartyState(
      format,
      library,
      serverSets: serverSets ?? MemeServerAccess.instance.loadedSets,
    );
  }
  return null;
}

/// Before hosting a Meme-Party: the host confirms or changes the sets (all
/// must be on this device in the chosen version, or on the server) and gets
/// the quiz to host, or `null` when cancelled. Other quizzes come back
/// unchanged.
Future<Quiz?> prepareMemeHosting(
  BuildContext context,
  Quiz quiz, {
  List<Quiz> quizzes = const [],
  SaveQuizzes? saveQuizzes,
}) async {
  if (quiz.format is! MemeFormat) return quiz;
  await MemeLibraryAccess.instance.load();
  // Known before the dialog opens, so a server set never looks missing
  // for a moment. Without a server this returns at once.
  await MemeServerAccess.instance.loadCatalog(refresh: true);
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

  /// Loading the templates of the server sets.
  bool _loading = false;

  /// Name of the server set that could not be loaded.
  String? _failed;

  /// Loads the templates of the chosen server sets (no pictures) and hands
  /// back the quiz with the sets as the server names them.
  Future<void> _host(MemeLibrary library) async {
    final access = MemeServerAccess.instance;
    final navigator = Navigator.of(context);
    final server = access.serverSetsOf(format.sets, library);
    if (server.isNotEmpty) {
      setState(() {
        _loading = true;
        _failed = null;
      });
      try {
        await access.loadSets(format.sets, library);
      } on MemeServerSetFailure catch (failure) {
        if (mounted) {
          setState(() {
            _loading = false;
            _failed = failure.setName;
          });
        }
        return;
      }
      if (!mounted) return;
    }
    final byId = {for (final set in server) set.id: set.ref};
    navigator.pop(
      widget.quiz.copyWith(
        format: format.copyWith(
          sets: [for (final ref in format.sets) byId[ref.id] ?? ref],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<MemeLibrary?>(
    valueListenable: MemeLibraryAccess.instance.library,
    builder: (context, library, _) {
      final onServer = {
        for (final set in MemeServerAccess.instance.serverSetsOf(
          format.sets,
          library ?? const MemeLibrary(),
        ))
          set.id,
      };
      final missing = [
        for (final ref in library?.missing(format.sets) ?? format.sets)
          if (!onServer.contains(ref.id)) ref,
      ];
      // A party started without a quiz on a device without any sets.
      final nothingToChoose =
          format.sets.isEmpty &&
          (library?.sets.isEmpty ?? false) &&
          MemeServerAccess.instance.catalog.value.isEmpty;
      final ready = format.sets.isNotEmpty && missing.isEmpty && !_loading;
      final scheme = Theme.of(context).colorScheme;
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
                    'Gespielt werden diese Meme-Sets. Jedes Gerät braucht sie in genau dieser Version; im selben WLAN kann es sie direkt vom Host laden.',
                  ),
                ),
                if (MemeServerAccess.instance.catalog.value.isNotEmpty) ...[
                  const SizedBox(height: QuizmoSpace.sm),
                  Text(
                    context.tr(
                      'Sets auf dem Server muss niemand importieren: Im WLAN und in verschlüsselten Internet-Räumen lädt jedes Gerät nur die Bilder, die es gerade zeigt.',
                    ),
                  ),
                ],
                // A browser always plays on the server of its page, so that
                // one may hold sets this browser has no key for yet.
                if (MemeServerAccess.inBrowser &&
                    serverLibrarySupported &&
                    MemeServerAccess.instance.catalog.value.isEmpty) ...[
                  const SizedBox(height: QuizmoSpace.sm),
                  Text(
                    context.tr(
                      'Liegen auf diesem Server feste Meme-Sets? Dann lass diesen Browser dafür freischalten. Eigene Sets gehen auch so.',
                    ),
                    key: const ValueKey('meme-prepare-unlock-hint'),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      key: const ValueKey('meme-prepare-unlock'),
                      onPressed: _loading
                          ? null
                          : () async {
                              await showServerLibraryDialog(context);
                              if (mounted) setState(() {});
                            },
                      icon: const Icon(Icons.key_outlined),
                      label: Text(context.tr('Feste Meme-Sets vom Server')),
                    ),
                  ),
                ],
                const SizedBox(height: QuizmoSpace.md),
                MemeSetPicker(
                  selected: format.sets,
                  onChanged: (sets) => setState(() {
                    format = format.copyWith(sets: sets);
                    _failed = null;
                  }),
                ),
                if (_loading) ...[
                  const SizedBox(height: QuizmoSpace.md),
                  Text(
                    context.tr('Vorlagen werden vom Server geladen …'),
                    key: const ValueKey('meme-prepare-loading'),
                  ),
                  const SizedBox(height: QuizmoSpace.xs),
                  const LinearProgressIndicator(),
                ],
                if (_failed case final name?) ...[
                  const SizedBox(height: QuizmoSpace.md),
                  DecoratedBox(
                    key: const ValueKey('meme-prepare-server-error'),
                    decoration: BoxDecoration(
                      color: scheme.errorContainer,
                      borderRadius: BorderRadius.circular(QuizmoRadius.sm),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(QuizmoSpace.md),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ExcludeSemantics(
                            child: Icon(
                              Icons.cloud_off_outlined,
                              size: 20,
                              color: scheme.onErrorContainer,
                            ),
                          ),
                          const SizedBox(width: QuizmoSpace.md),
                          Expanded(
                            child: Text(
                              context.tr(
                                'Das Set „{0}“ konnte nicht vom Server geladen werden. Prüfe die Verbindung und versuche es erneut.',
                                [name],
                              ),
                              style: TextStyle(color: scheme.onErrorContainer),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (missing.isNotEmpty || nothingToChoose) ...[
                  const SizedBox(height: QuizmoSpace.md),
                  OutlinedButton.icon(
                    key: const ValueKey('meme-prepare-import'),
                    onPressed: () => importMemeFiles(
                      context,
                      quizzes: widget.quizzes,
                      saveQuizzes: widget.saveQuizzes,
                    ),
                    icon: const Icon(Icons.file_open_outlined),
                    label: Text(
                      context.tr(
                        nothingToChoose
                            ? 'Meme-Sets importieren (ZIP)'
                            : 'Fehlende Sets importieren (ZIP)',
                      ),
                    ),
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
                ? () => _host(library ?? const MemeLibrary())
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
  const MemeHostPanel({
    required this.game,
    required this.engine,
    this.notice,
    super.key,
  });

  /// What the engine answered last, such as why no round could start.
  final String? notice;

  final GameState game;
  final QuizEngineBloc engine;

  @override
  Widget build(BuildContext context) => MemeLook(
    style: game.meme!.style,
    // Pictures of server sets are loaded by id when the game shows them.
    child: MemeServerPictures.forParty(
      game.meme,
      child: Builder(builder: _panel),
    ),
  );

  Widget _panel(BuildContext context) {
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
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
          Text(memePhaseText(context, meme), style: theme.textTheme.titleLarge),
          if (meme.deadlineMicros != null)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.sm),
              child: _Countdown(
                deadline: meme.deadlineMicros!,
                total: memePhaseSeconds(meme),
                engine: engine,
              ),
            ),
          if (waiting.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      Icons.hourglass_empty,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(
                    child: Text(
                      context.tr('Es fehlen noch: {0}', [waiting.join(', ')]),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: QuizmoSpace.md),
          if (meme.phase == MemePhase.voting)
            if (meme.currentEntry case final entry?)
              // Loose constraints: the meme keeps its format and stands in
              // the middle instead of being stretched to the panel's width.
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: Center(
                  heightFactor: 1,
                  child: MemeFrame(
                    seed: meme.votingIndex,
                    child: MemeView.entry(entry, meme.templates[entry.imageId]),
                  ),
                ),
              ),
          if (meme.phase == MemePhase.roundResult ||
              meme.phase == MemePhase.finished)
            MemeResultsList(results: meme.results, game: game),
          if (meme.history.isNotEmpty &&
              (meme.phase == MemePhase.roundResult ||
                  meme.phase == MemePhase.finished)) ...[
            const SizedBox(height: QuizmoSpace.md),
            Align(
              alignment: Alignment.centerLeft,
              child: MemeExportAllButton(game: game),
            ),
          ],
          if (notice case final notice?) ...[
            const SizedBox(height: QuizmoSpace.sm),
            Text(
              context.tr(notice),
              key: const ValueKey('meme-host-notice'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: QuizmoSpace.md),
          Wrap(
            spacing: QuizmoSpace.sm,
            runSpacing: QuizmoSpace.sm,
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
                // Rated by everybody without a clock: the host's turn.
                meme.votesComplete && meme.deadlineMicros == null
                    ? FilledButton.icon(
                        key: const ValueKey('meme-next'),
                        onPressed: () => engine.add(
                          NextMemeEvent(votingIndex: meme.votingIndex),
                        ),
                        icon: const Icon(Icons.skip_next),
                        label: Text(context.tr('Nächstes Meme')),
                      )
                    : OutlinedButton.icon(
                        key: const ValueKey('meme-next'),
                        onPressed: () => engine.add(
                          NextMemeEvent(votingIndex: meme.votingIndex),
                        ),
                        icon: const Icon(Icons.skip_next),
                        label: Text(context.tr('Nächstes Meme')),
                      ),
            ],
          ),
          // Starts the next round on its own (#103).
          if (game.isStarted) ...[
            const SizedBox(height: QuizmoSpace.md),
            AutopilotPanel(engine: engine),
          ],
        ],
      ),
    );
  }
}

/// The host's clock of a phase: the same line and time as on the phones.
class _Countdown extends StatelessWidget {
  const _Countdown({
    required this.deadline,
    required this.total,
    required this.engine,
  });
  final int deadline;
  final int total;
  final QuizEngineBloc engine;
  @override
  Widget build(BuildContext context) => MemeSecondsLeft(
    deadlineMicros: deadline,
    now: () => engine.hostNowMicros,
    builder: (context, seconds) => MemeClock(seconds: seconds, total: total),
  );
}

/// The seconds a phase of [meme] lasts, 0 without a limit: the full length
/// of its clock line (the pause once a meme is rated, #136).
int memePhaseSeconds(MemeState meme) => meme.phaseSeconds;

/// Counts down to [deadlineMicros] on the host clock [now] and builds with
/// the whole seconds left (never below 0). Rebuilds only when the second
/// changes, so nothing repaints in between.
class MemeSecondsLeft extends StatefulWidget {
  /// Creates the countdown.
  const MemeSecondsLeft({
    required this.deadlineMicros,
    required this.now,
    required this.builder,
    super.key,
  });

  /// When the phase ends, in host microseconds.
  final int deadlineMicros;

  /// The host clock in microseconds.
  final int Function() now;

  /// Draws the clock for the seconds left.
  final Widget Function(BuildContext context, int seconds) builder;

  @override
  State<MemeSecondsLeft> createState() => _MemeSecondsLeftState();
}

class _MemeSecondsLeftState extends State<MemeSecondsLeft> {
  Timer? _ticker;
  int? _shown;

  int _seconds() =>
      math.max(0, ((widget.deadlineMicros - widget.now()) / 1000000).ceil());

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted && _seconds() != _shown) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _shown = _seconds());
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
  MemePhase.voting when meme.votesComplete => context.tr(
    'Meme {0} von {1}: Bewertung abgeschlossen.',
    [meme.votingIndex + 1, meme.votingOrder.length],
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
  Widget build(BuildContext context) => MemeLook(
    style: game.meme!.style,
    child: Builder(builder: _panel),
  );

  Widget _panel(BuildContext context) {
    final meme = game.meme!;
    final scoring = meme.scoring;
    Widget number(
      String key,
      String label,
      num value,
      MemeScoring Function(num) change, {
      bool decimal = false,
    }) => SizedBox(
      width: 210,
      child: CommitField(
        key: ValueKey('meme-scoring-$key-$value'),
        initialValue: decimal ? context.decimals('$value') : '$value',
        keyboardType: TextInputType.numberWithOptions(
          signed: true,
          decimal: decimal,
        ),
        decoration: InputDecoration(labelText: label),
        onCommit: (text) {
          final parsed = decimal
              ? double.tryParse(text.replaceAll(',', '.'))
              : int.tryParse(text);
          if (parsed == null) return false;
          engine.add(SetMemeScoringEvent(change(parsed)));
          return true;
        },
      ),
    );
    MemeScoring copy({
      int? like,
      int? neutral,
      int? dislike,
      double? multiplier,
      double? buddy,
      int? malus,
    }) => MemeScoring(
      like: like ?? scoring.like,
      neutral: neutral ?? scoring.neutral,
      dislike: dislike ?? scoring.dislike,
      multiplier: multiplier ?? scoring.multiplier,
      buddyLikes: buddy ?? scoring.buddyLikes,
      buddyMalusPercent: malus ?? scoring.buddyMalusPercent,
    );
    // Rounds, times, rerolls and extra texts of this session (#160).
    Widget setting(
      String key,
      String label,
      int value,
      SetMemeRoundSettingsEvent Function(int) change,
    ) => SizedBox(
      width: 270,
      child: CommitField(
        key: ValueKey('meme-setting-$key-$value'),
        initialValue: '$value',
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: label),
        onCommit: (text) {
          final parsed = int.tryParse(text);
          if (parsed == null) return false;
          if (parsed != value) engine.add(change(parsed));
          return true;
        },
      ),
    );
    final players = game.orderedPlayerIds;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    return PanelCard(
      key: const ValueKey('meme-host-settings'),
      title: context.tr('Meme-Party: Punkte und Geräte'),
      icon: Icons.tune,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(
              'Punkte eines Memes = Bewertungspunkte × (1 + Multiplikator × Zustimmung). Zustimmung = (Likes + {0} × Buddys − Dislikes) / mögliche Bewerter. Wer nicht alles bewertet, bekommt anteilig; ohne Meme Buddy gibt es den Abzug.',
              [DecimalText(memeBuddyLikes(scoring))],
            ),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: QuizmoSpace.lg),
          Wrap(
            spacing: QuizmoSpace.md,
            runSpacing: QuizmoSpace.md,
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
                'buddy',
                context.tr('Buddy zählt … Likes'),
                scoring.buddyLikes,
                (v) => copy(buddy: v.toDouble()),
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
          SwitchListTile(
            key: const ValueKey('meme-manual-voting'),
            contentPadding: EdgeInsets.zero,
            value: meme.manualVoting,
            onChanged: (value) => engine.add(SetMemeManualVotingEvent(value)),
            title: Text(context.tr('Bewerten ohne Zeitlimit')),
            subtitle: Text(
              context.tr(
                'Kein Countdown beim Bewerten, und es geht nicht von selbst weiter: Haben alle bewertet, schaltest du (oder der Autopilot) zum nächsten Meme.',
              ),
            ),
          ),
          const Divider(height: QuizmoSpace.xl),
          Text(
            context.tr('Runden und Zeiten'),
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: QuizmoSpace.xs),
          Text(
            context.tr(
              'Gilt sofort und nur für diese Sitzung, das Quiz behält seine Werte. Eine geänderte Zeit zählt ab dem Beginn der laufenden Phase; schon genutztes Neu ziehen und Zusatztexte bleiben.',
            ),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          Wrap(
            key: const ValueKey('meme-round-settings'),
            spacing: QuizmoSpace.md,
            runSpacing: QuizmoSpace.md,
            children: [
              setting(
                'rounds',
                context.tr('Runden'),
                meme.rounds,
                (v) => SetMemeRoundSettingsEvent(rounds: v),
              ),
              setting(
                'write',
                context.tr('Zeit zum Beschriften (s, 0 = ohne)'),
                meme.writeSeconds,
                (v) => SetMemeRoundSettingsEvent(writeSeconds: v),
              ),
              setting(
                'vote',
                context.tr('Zeit pro Bewertung (s, 0 = ohne)'),
                meme.voteSeconds,
                (v) => SetMemeRoundSettingsEvent(voteSeconds: v),
              ),
              setting(
                'rerolls',
                context.tr('Neu ziehen pro Runde'),
                meme.rerolls,
                (v) => SetMemeRoundSettingsEvent(rerolls: v),
              ),
              setting(
                'extras',
                context.tr('Eigene Zusatztexte'),
                meme.extraTexts,
                (v) => SetMemeRoundSettingsEvent(extraTexts: v),
              ),
            ],
          ),
          const Divider(height: QuizmoSpace.xl),
          Text(context.tr('Stil der Party'), style: theme.textTheme.titleSmall),
          const SizedBox(height: QuizmoSpace.xs),
          Text(
            context.tr(
              'So sieht die Meme-Party auf dem TV und allen Handys aus. Du kannst jederzeit wechseln.',
            ),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          Wrap(
            spacing: QuizmoSpace.sm,
            runSpacing: QuizmoSpace.sm,
            children: [
              for (final style in LookStyle.values)
                LookStylePreview(
                  key: ValueKey('meme-style-${style.name}'),
                  style: style,
                  selected: meme.style == style,
                  onTap: () => engine.add(SetMemeStyleEvent(style)),
                ),
            ],
          ),
          const SizedBox(height: QuizmoSpace.sm),
          SwitchListTile(
            key: const ValueKey('meme-style-shuffle'),
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('Jede Runde ein anderer Stil')),
            subtitle: Text(
              context.tr(
                'Ab der zweiten Runde wählt der Zufall den Stil der Runde.',
              ),
            ),
            value: meme.shuffleStyle,
            onChanged: (value) => engine.add(SetMemeStyleShuffleEvent(value)),
          ),
          const Divider(height: QuizmoSpace.xl),
          Text(context.tr('Vorlagen'), style: theme.textTheme.titleSmall),
          const SizedBox(height: QuizmoSpace.xs),
          Text(
            context.tr(
              'Spieler bewerten beim Beschriften ihre Vorlage und können ihre eigenen Textfelder vorschlagen.',
            ),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          MemeTemplateReviewButton(meme: meme, engine: engine),
          if (meme.sets.length > 1 && meme.setSizes.isNotEmpty) ...[
            const Divider(height: QuizmoSpace.xl),
            MemeSessionShares(meme: meme, engine: engine),
          ],
          if (meme.sets.isNotEmpty) ...[
            const Divider(height: QuizmoSpace.xl),
            Text(
              context.tr('Download-Links für Spieler'),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: QuizmoSpace.xs),
            Text(
              context.tr(
                'Wem ein Set fehlt, sieht diese Adressen mit QR-Code und kann die ZIP dort herunterladen. Gilt nur für diese Sitzung.',
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const SizedBox(height: QuizmoSpace.sm),
            MemeDownloadLinkFields(meme: meme, engine: engine),
          ],
          const Divider(height: QuizmoSpace.xl),
          Text(context.tr('Geräte'), style: theme.textTheme.titleSmall),
          if (!meme.streamed &&
              players.any(
                (player) => (meme.missingSets[player] ?? const []).any(
                  meme.serverSetIds.contains,
                ),
              ))
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.xs),
              child: Row(
                key: const ValueKey('meme-server-sets-hint'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 20,
                    color: colors.warning,
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(
                    child: Text(
                      context.tr(
                        'Die Sets vom Server erreichen andere Geräte nur in einem verschlüsselten Raum. Schalte ihn unter Einstellungen → Experimentell ein und öffne den Raum neu.',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (players.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.xs),
              child: Text(
                context.tr('Noch niemand beigetreten.'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          for (final id in players)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              // An own mark for every state; the line below says it in words.
              leading: switch (meme.missingSets[id]) {
                final missing? when missing.isNotEmpty => Icon(
                  Icons.error_outline,
                  color: colors.warning,
                ),
                null => Icon(
                  Icons.hourglass_empty,
                  color: scheme.onSurfaceVariant,
                ),
                _ => Icon(Icons.check_circle_outline, color: colors.success),
              },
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
    this.celebrate = false,
    this.round,
    super.key,
  });

  final List<MemeResult> results;
  final GameState game;
  final double maxMemeHeight;

  /// The round of [results] (file names of saved memes); the current one
  /// when `null`.
  final int? round;

  /// Plays the style's finale over the best meme (the player's round
  /// result); the host's list stays calm.
  final bool celebrate;

  @override
  Widget build(BuildContext context) {
    final meme = game.meme;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    Widget card(int index, MemeResult result) {
      final place = memeResultPlace(results, result);
      final wins = place == 1;
      final notes = [
        if (result.ratedShare < 1)
          context.tr('{0} % bewertet', [(result.ratedShare * 100).round()]),
        if (!result.gaveBuddy) context.tr('kein Meme Buddy vergeben'),
      ];
      return Card(
        key: ValueKey('meme-result-${result.authorId}'),
        // From the scheme, so the text keeps its contrast under a quiz
        // design whose background is darker or lighter than the app's.
        color: scheme.surfaceContainerLow,
        // The best meme of the round: a stronger edge and the cup next to
        // the name, on top of its place number.
        shape: wins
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
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxMemeHeight),
                // Room for what a style hangs over the edge of its frame.
                child: Padding(
                  padding: const EdgeInsets.all(QuizmoSpace.sm),
                  child: Center(
                    heightFactor: 1,
                    child: MemeFrame(
                      radius: QuizmoRadius.sm,
                      seed: index,
                      highlight: wins,
                      child: MemeView.entry(
                        result.entry,
                        meme?.templates[result.entry.imageId],
                        boxes: result.boxes,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: QuizmoSpace.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (wins) ...[
                    ExcludeSemantics(
                      child: Icon(
                        Icons.emoji_events_outlined,
                        size: 22,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(width: QuizmoSpace.xs),
                  ],
                  Expanded(
                    child: Text(
                      '$place. ${game.players[result.authorId]?.name ?? result.authorId}',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
                  Text(
                    context.tr('{0} Punkte', [result.points]),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  IconButton(
                    key: ValueKey('meme-save-${result.authorId}'),
                    tooltip: context.tr('Meme speichern'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => saveMemeResult(
                      context,
                      result: result,
                      game: game,
                      round: round ?? meme?.round ?? 1,
                      place: place,
                    ),
                    icon: const Icon(Icons.download_outlined),
                  ),
                ],
              ),
              const SizedBox(height: QuizmoSpace.xs),
              MemeTally(result: result),
              if (notes.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: QuizmoSpace.xs),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExcludeSemantics(
                        child: Icon(
                          Icons.info_outline,
                          size: 16,
                          color: colors.warning,
                        ),
                      ),
                      const SizedBox(width: QuizmoSpace.xs),
                      Expanded(
                        child: Text(
                          notes.join(' · '),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // As many columns as fit, sharing the width: one on a phone.
        const gap = QuizmoSpace.md;
        final width = constraints.maxWidth;
        final columns = width.isFinite
            ? math.max(1, ((width + gap) / (_minCardWidth + gap)).floor())
            : 1;
        final cardWidth = width.isFinite
            ? math.min(_maxCardWidth, (width - gap * (columns - 1)) / columns)
            : _minCardWidth;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (index, result) in results.indexed)
              SizedBox(
                width: cardWidth,
                // The player's own result: the best meme sets off the
                // style's finale.
                child: celebrate && index == 0
                    ? MemeFx(
                        kind: MemeFxKind.winner,
                        trigger: result.authorId,
                        playOnAppear: true,
                        child: card(index, result),
                      )
                    : card(index, result),
              ),
          ],
        );
      },
    );
  }

  static const double _minCardWidth = 240;
  static const double _maxCardWidth = 420;
}

/// The ratings of a meme as four counters (likes, neutral, dislikes, Meme
/// Buddys). Screen readers get the words of [memeTallyText].
class MemeTally extends StatelessWidget {
  /// Creates the counters of [result].
  const MemeTally({
    required this.result,
    this.size = 16,
    this.fontSize,
    this.color,
    super.key,
  });

  final MemeResult result;

  /// Size of the icons.
  final double size;

  /// Size of the numbers, a little below [size] by default.
  final double? fontSize;

  /// Colour of icons and numbers, `onSurfaceVariant` by default.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tint = color ?? theme.colorScheme.onSurfaceVariant;
    final words = memeTallyText(context, result);
    return Tooltip(
      message: words,
      excludeFromSemantics: true,
      child: Semantics(
        label: words,
        child: ExcludeSemantics(
          child: Wrap(
            spacing: size * 0.75,
            runSpacing: QuizmoSpace.xs,
            children: [
              for (final (icon, count) in [
                (Icons.thumb_up_alt_outlined, result.likes),
                (Icons.sentiment_neutral, result.neutrals),
                (Icons.thumb_down_alt_outlined, result.dislikes),
                (Icons.star, result.buddies),
              ])
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: size, color: tint),
                    SizedBox(width: size * 0.25),
                    Text(
                      '$count',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontSize: fontSize ?? size * 0.9,
                        height: 1.2,
                        color: tint,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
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

/// How many likes a Meme Buddy counts: `2`, `1.5`.
String memeBuddyLikes(MemeScoring scoring) {
  final likes = scoring.buddyLikes;
  return likes == likes.roundToDouble() ? '${likes.round()}' : '$likes';
}

/// "Likes: 3 · Neutral: 1 · Dislikes: 0 · Meme Buddys: 1": the ratings of a
/// meme in words.
String memeTallyText(BuildContext context, MemeResult result) => context.tr(
  'Likes: {0} · Neutral: {1} · Dislikes: {2} · Meme Buddys: {3}',
  [result.likes, result.neutrals, result.dislikes, result.buddies],
);
