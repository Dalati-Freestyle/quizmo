/// The page players see once the quiz is over.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../common/player_avatar.dart';
import '../common/awards_view.dart';
import '../common/browser_exit_guard.dart';
import '../common/circus.dart';
import '../common/lobby_totals_view.dart';
import '../common/protocol_view.dart';
import '../common/question_media_view.dart';
import '../common/quizmo_theme.dart';
import '../common/score_progress_chart.dart';
import '../common/stage_beside.dart';
import '../l10n/app_localizations.dart';
import 'protocol_pdf.dart' deferred as protocol_pdf;
import 'question_ratings_view.dart';

/// Final standings with the own placement highlighted, plus the protocol to
/// view and download.
///
/// Everything is rendered from [GameState.protocol], which arrives with the
/// last snapshot, so the page keeps working after the host closed the room.
/// Nothing is stored in the browser: a reload after the session ended loses
/// the page, which is why it warns before leaving.
class PlayerFinalPage extends StatefulWidget {
  /// Creates the page.
  const PlayerFinalPage({
    required this.game,
    required this.playerId,
    this.ratings = const {},
    this.onRate,
    super.key,
  });

  /// Last snapshot; [GameState.protocol] must be set.
  final GameState game;

  /// The viewing player.
  final String? playerId;

  /// The player's own thumbs for the questions (#173).
  final Map<String, bool> ratings;

  /// Sends a thumb; `null` once the host is gone.
  final void Function(String questionId, bool? up)? onRate;

  @override
  State<PlayerFinalPage> createState() => _PlayerFinalPageState();
}

class _PlayerFinalPageState extends State<PlayerFinalPage> {
  bool _downloading = false;

  /// The range of the chart, used for the PDF as well (#77).
  (int, int)? _chartRange;

  @override
  void initState() {
    super.initState();
    setProtocolExitGuard(true);
  }

  @override
  void dispose() {
    setProtocolExitGuard(false);
    super.dispose();
  }

  GameProtocol get _protocol => widget.game.protocol!;

  Future<void> _download() async {
    setState(() => _downloading = true);
    final messenger = ScaffoldMessenger.of(context);
    String tr(String key, [List<Object?> args = const []]) =>
        context.tr(key, args);
    final design = widget.game.design;
    try {
      // The logo of the quiz design (#97); the PDF goes without it when the
      // host is gone.
      final logo = design.logo == null
          ? null
          : await loadSessionMedia(context, design.logo!);
      await protocol_pdf.loadLibrary();
      final saved = await protocol_pdf.downloadProtocolPdf(
        _protocol,
        tr,
        chartRange: _chartRange,
        accentColor: design.accentColor,
        logo: logo,
      );
      if (saved) {
        messenger.showSnackBar(
          SnackBar(content: Text(tr('Protokoll gespeichert.'))),
        );
      }
    } on Object catch (error) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(tr('PDF konnte nicht erstellt werden: {0}', [error])),
        ),
      );
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  void _view() {
    final own = _protocol.standingOf(widget.playerId)?.id;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(context.tr('Spielprotokoll'))),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: ProtocolView(protocol: _protocol, highlightId: own),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final protocol = _protocol;
    final scheme = theme.colorScheme;
    final own = protocol.standingOf(widget.playerId);
    final won = own?.place == 1;
    // Marquee gold, the same in both themes.
    final dark = scheme.brightness == Brightness.dark;
    final gold = QuizmoColors.of(context).marquee;
    final onGold = QuizmoColors.of(context).onMarquee;
    final ownColor = won ? onGold : scheme.onSurface;
    // The show: title, podium and the own result.
    final show = <Widget>[
      Text(context.tr('Quiz beendet'), style: theme.textTheme.displaySmall),
      const SizedBox(height: QuizmoSpace.xs),
      Text(
        protocol.title,
        style: theme.textTheme.titleMedium?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w400,
        ),
      ),
      // The TV view next to it has the podium.
      if (protocol.standings.isNotEmpty && !StageBeside.of(context)) ...[
        const SizedBox(height: QuizmoSpace.xl),
        // The list below says the same in words.
        ExcludeSemantics(
          child: _Podium(
            standings: protocol.standings.take(3).toList(),
            ownId: own?.id,
            gold: gold,
            onGold: onGold,
          ),
        ),
      ],
      if (own != null) ...[
        const SizedBox(height: QuizmoSpace.lg),
        // The own result on the show sign; the bulbs run for the
        // winner, for a moment.
        MarqueeFrame(
          chaseFor: won ? const Duration(milliseconds: 2600) : Duration.zero,
          child: Card(
            key: const ValueKey('own-placement'),
            margin: EdgeInsets.zero,
            color: won ? gold : scheme.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.all(QuizmoSpace.lg),
              child: Row(
                children: [
                  // The place as the one big number of the page.
                  ExcludeSemantics(
                    child: Text(
                      '${own.place}',
                      style: theme.textTheme.displayMedium?.copyWith(
                        fontSize: 56,
                        height: 1,
                        color: won
                            ? onGold
                            : dark
                            ? gold
                            : scheme.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: QuizmoSpace.lg),
                  Expanded(
                    child: Text(
                      context.tr(
                        own.isTeam
                            ? protocol.usesChips
                                  ? 'Dein Team {0} belegt Platz {1} von {2} mit {3} Chips.'
                                  : 'Dein Team {0} belegt Platz {1} von {2} mit {3} Punkten.'
                            : protocol.usesChips
                            ? 'Du belegst Platz {1} von {2} mit {3} Chips.'
                            : 'Du belegst Platz {1} von {2} mit {3} Punkten.',
                        [
                          own.name,
                          own.place,
                          protocol.standings.length,
                          own.score,
                        ],
                      ),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: ownColor,
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ];
    final standings = <Widget>[
      if (protocol.awards.isNotEmpty) ...[
        AwardsList(
          awards: protocol.awards,
          ownIds: {?widget.playerId, ?own?.id},
        ),
        const SizedBox(height: QuizmoSpace.lg),
      ],
      Text(context.tr('Platzierung'), style: theme.textTheme.titleLarge),
      const SizedBox(height: QuizmoSpace.sm),
      FinalStandingsList(protocol: protocol, highlightId: own?.id),
      // In a lobby with several quizzes: the overall standing with this
      // quiz counted (#141, #143).
      if (!widget.game.lobbyTotals.isEmpty) ...[
        const SizedBox(height: QuizmoSpace.xl),
        LobbyTotalsView(
          game: widget.game,
          totals: widget.game.lobbyTotals.plus(widget.game, protocol.title),
          highlightId: own?.id,
        ),
      ],
    ];
    // Protocol buttons and the note that it is not kept.
    final actions = <Widget>[
      Wrap(
        spacing: QuizmoSpace.md,
        runSpacing: QuizmoSpace.sm,
        children: [
          FilledButton.icon(
            key: const ValueKey('view-protocol'),
            icon: const Icon(Icons.article_outlined),
            label: Text(context.tr('Protokoll ansehen')),
            onPressed: _view,
          ),
          OutlinedButton.icon(
            key: const ValueKey('download-protocol'),
            icon: _downloading
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.picture_as_pdf_outlined),
            label: Text(context.tr('Als PDF herunterladen')),
            onPressed: _downloading ? null : _download,
          ),
        ],
      ),
      const SizedBox(height: QuizmoSpace.lg),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 20,
            color: QuizmoColors.of(context).warning,
          ),
          const SizedBox(width: QuizmoSpace.sm),
          Expanded(
            child: Text(
              context.tr(
                'Das Protokoll wird nicht gespeichert. Sobald der Spielleiter die Sitzung geschlossen hat, ist es nach dem Neuladen oder Schließen dieser Seite weg. Lade es vorher herunter, wenn du es behalten möchtest.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    ];
    final chart = <Widget>[
      if (protocol.questions.isNotEmpty && widget.game.meme == null) ...[
        const SizedBox(height: QuizmoSpace.lg),
        QuestionRatingsView(
          questions: protocol.questions,
          ratings: widget.ratings,
          onRate: widget.onRate,
        ),
      ],
      // The course of the game closes the page; the protocol
      // buttons stay within reach right below the standings.
      const SizedBox(height: QuizmoSpace.xl),
      ScoreProgressChart(
        protocol: protocol,
        onRangeChanged: (range) => _chartRange = range,
      ),
    ];
    const gap = SizedBox(height: QuizmoSpace.xl);
    return LayoutBuilder(
      builder: (context, constraints) {
        // A wide window shows the show and the standings side by side.
        final wide = constraints.maxWidth >= 720;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(QuizmoSpace.xl),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 1040 : 560),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [...show, gap, ...actions],
                          ),
                        ),
                        const SizedBox(width: QuizmoSpace.xxl),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [...standings, ...chart],
                          ),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ...show,
                        gap,
                        ...standings,
                        gap,
                        ...actions,
                        ...chart,
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// The winners' podium: the first place in the middle and highest, the
/// second to its left, the third to its right. Shared places stand equally
/// high. Rises once.
class _Podium extends StatelessWidget {
  const _Podium({
    required this.standings,
    required this.ownId,
    required this.gold,
    required this.onGold,
  });

  /// The best three (or fewer), best first.
  final List<ProtocolStanding> standings;

  /// The standing of the viewer, marked on its step.
  final String? ownId;

  final Color gold;
  final Color onGold;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Left to right: second, first, third.
    final order = [
      if (standings.length > 1) standings[1],
      standings[0],
      if (standings.length > 2) standings[2],
    ];
    Widget step(ProtocolStanding standing) {
      final first = standing.place == 1;
      final height = switch (standing.place) {
        1 => 96.0,
        2 => 68.0,
        _ => 48.0,
      };
      return Expanded(
        // The winner's step is a little wider: the poster face needs room.
        flex: first ? 5 : 4,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (standing.id == ownId)
              Icon(Icons.person_pin_circle, size: 20, color: scheme.onSurface),
            PlayerAvatar(standing.id, size: first ? 56 : 40, gap: 0),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.xs),
              child: Text(
                standing.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                // The winner's name in the poster face.
                style: first
                    ? theme.textTheme.displaySmall?.copyWith(
                        fontSize: 16,
                        height: 1.2,
                      )
                    : theme.textTheme.titleSmall,
              ),
            ),
            Text(
              '${standing.score}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: QuizmoSpace.xs),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.3, end: 1),
              duration: QuizmoMotion.of(context, QuizmoMotion.slow),
              curve: QuizmoMotion.enter,
              builder: (context, grow, child) =>
                  SizedBox(height: height * grow, child: child),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: first ? gold : scheme.surfaceContainerHighest,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(QuizmoRadius.sm),
                  ),
                  border: Border.all(
                    color: first ? gold : scheme.outlineVariant,
                    width: 1.5,
                  ),
                ),
                child: Center(
                  child: FittedBox(
                    child: Text(
                      '${standing.place}',
                      style: theme.textTheme.displaySmall?.copyWith(
                        fontSize: first ? 36 : 24,
                        height: 1,
                        color: first ? onGold : scheme.onSurfaceVariant,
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

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final (index, standing) in order.indexed) ...[
          if (index > 0) const SizedBox(width: QuizmoSpace.sm),
          step(standing),
        ],
      ],
    );
  }
}
