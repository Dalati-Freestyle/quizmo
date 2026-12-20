/// The TV end screen with the final standings.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/game_protocol.dart';
import '../l10n/app_localizations.dart';
import '../common/awards_view.dart';
import '../common/circus.dart';
import '../common/elimination_label.dart';
import '../common/quizmo_theme.dart';
import '../common/score_progress_chart.dart';
import '../../core/models/score_chart.dart';

/// Final standings for the 1920×1080 TV canvas.
///
/// Shows at most [rowsPerPage] rows at once and pages through longer lists
/// automatically, because nobody operates the TV.
class TvFinalStage extends StatefulWidget {
  /// Creates the stage.
  const TvFinalStage({
    required this.protocol,
    this.review,
    this.rowsPerPage = 8,
    this.pageDuration = const Duration(seconds: 10),
    super.key,
  });

  /// Protocol of the finished game.
  final GameProtocol protocol;

  /// Optional final solution overview shown next to the standings.
  final Widget? review;

  /// Maximum number of leaderboard rows on screen.
  final int rowsPerPage;

  /// How long one page of a long leaderboard stays visible.
  final Duration pageDuration;

  @override
  State<TvFinalStage> createState() => _TvFinalStageState();
}

class _TvFinalStageState extends State<TvFinalStage> {
  int _page = 0;
  Timer? _timer;

  /// The awards (#165) open the finale, then the standings follow.
  late bool _awards = widget.protocol.awards.isNotEmpty;
  Timer? _awardsTimer;

  int get _pages => (widget.protocol.standings.length / widget.rowsPerPage)
      .ceil()
      .clamp(1, 1 << 20);

  @override
  void initState() {
    super.initState();
    if (_awards) {
      _awardsTimer = Timer(
        TvAwardsStage.durationFor(widget.protocol.awards.length),
        () => setState(() {
          _awards = false;
          _page = 0;
        }),
      );
    }
    _timer = Timer.periodic(widget.pageDuration, (_) {
      if (_pages > 1) setState(() => _page = (_page + 1) % _pages);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _awardsTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final protocol = widget.protocol;
    if (_awards && protocol.awards.isNotEmpty) {
      return TvAwardsStage(awards: protocol.awards);
    }
    final page = _page % _pages;
    final rows = protocol.standings
        .skip(page * widget.rowsPerPage)
        .take(widget.rowsPerPage)
        .toList();
    final unit = protocol.usesChips
        ? context.tr('Chips')
        : context.tr('Punkte');
    final frame = BoxDecoration(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(QuizmoRadius.xl),
      border: Border.all(color: scheme.outlineVariant, width: 1.5),
    );
    // The finale: the first page opens with the podium of the top three.
    final onPodium = page == 0 ? math.min(3, rows.length) : 0;
    final standings = Container(
      padding: const EdgeInsets.all(QuizmoSpace.xxl),
      decoration: frame,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.emoji_events, size: 64, color: scheme.primary),
              const SizedBox(width: QuizmoSpace.xl),
              Expanded(
                child: Text(
                  context.tr('Endstand'),
                  style: theme.textTheme.displaySmall?.copyWith(fontSize: 60),
                ),
              ),
              if (_pages > 1)
                Text(
                  context.tr('Seite {0} von {1}', [page + 1, _pages]),
                  style: TextStyle(
                    fontSize: 28,
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          const SizedBox(height: QuizmoSpace.xl),
          if (rows.isEmpty)
            Text(
              context.tr('No scores yet.'),
              style: TextStyle(fontSize: 32, color: scheme.onSurfaceVariant),
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final below =
                    constraints.maxHeight -
                    (onPodium > 0 ? _podiumHeight + QuizmoSpace.lg : 0);
                final slots = math.max(widget.rowsPerPage - onPodium, 1);
                final rowHeight = math.min(_maxRowHeight, below / slots);
                // With few participants the podium takes the room the
                // missing rows leave.
                final podiumHeight =
                    (constraints.maxHeight -
                            QuizmoSpace.lg -
                            (rows.length - onPodium) * rowHeight)
                        .clamp(_podiumHeight, _podiumHeight * 1.6);
                return Column(
                  // A podium alone stands in the middle of the stage.
                  mainAxisAlignment: onPodium == rows.length
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.start,
                  children: [
                    if (onPodium > 0) ...[
                      _podium(
                        context,
                        rows.take(onPodium).toList(),
                        unit,
                        podiumHeight,
                      ),
                      const SizedBox(height: QuizmoSpace.lg),
                    ],
                    for (final standing in rows.skip(onPodium))
                      SizedBox(
                        // A short list gets taller rows, a full page shares
                        // the height.
                        height: rowHeight,
                        child: _row(context, standing, unit),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
    final review = widget.review;
    final hasChart =
        protocol.progress.isNotEmpty &&
        ScoreChartWindow.phaseCount(protocol.progress) > 1;
    final chart = hasChart
        ? Container(
            key: const ValueKey('tv-final-chart'),
            padding: const EdgeInsets.all(QuizmoSpace.xxl),
            decoration: frame,
            child: ScoreProgressChart(protocol: protocol, large: true),
          )
        : null;
    if (review == null && chart == null) return standings;
    // With the solution overview the right side alternates between it and
    // the chart; both keep their state while hidden.
    final showChart = chart != null && (review == null || _page.isOdd);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: standings),
        const SizedBox(width: 40),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (review != null) Offstage(offstage: showChart, child: review),
              if (chart != null) Offstage(offstage: !showChart, child: chart),
            ],
          ),
        ),
      ],
    );
  }

  /// Tallest a row gets when few participants share the page.
  static const double _maxRowHeight = 96;

  /// Height of the podium of the top three.
  static const double _podiumHeight = 300;

  static List<String> _details(BuildContext context, ProtocolStanding s) => [
    ?eliminatedAtLabel(context.tr, s.eliminatedAt),
    if (s.memberNames.isNotEmpty) s.memberNames.join(', '),
  ];

  /// Second, first, third: the winner stands highest, in the middle.
  Widget _podium(
    BuildContext context,
    List<ProtocolStanding> top,
    String unit,
    double height,
  ) => SizedBox(
    height: height,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          flex: 3,
          child: top.length > 1
              ? _podiumStep(context, top[1], unit, height, step: 1)
              : const SizedBox.shrink(),
        ),
        const SizedBox(width: QuizmoSpace.lg),
        Expanded(
          flex: 4,
          child: _podiumStep(context, top[0], unit, height, step: 0),
        ),
        const SizedBox(width: QuizmoSpace.lg),
        Expanded(
          flex: 3,
          child: top.length > 2
              ? _podiumStep(context, top[2], unit, height, step: 2)
              : const SizedBox.shrink(),
        ),
      ],
    ),
  );

  Widget _podiumStep(
    BuildContext context,
    ProtocolStanding standing,
    String unit,
    double height, {
    required int step,
  }) {
    // Everything grows with the podium.
    final scale = height / _podiumHeight;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final wins = step == 0;
    final details = _details(context, standing);
    final members = details.isEmpty
        ? null
        : Text(
            details.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 22,
              height: 1.25,
              color: scheme.onSurfaceVariant,
            ),
          );
    final name = wins
        // The winner's name on the marquee; the bulbs chase for a moment.
        ? MarqueeFrame(
            bulb: 10,
            gap: 20,
            inset: 22,
            radius: QuizmoRadius.lg,
            chaseFor: const Duration(seconds: 5),
            chaseKey: standing.id,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.md),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      standing.name,
                      maxLines: 1,
                      style: theme.textTheme.displaySmall?.copyWith(
                        fontSize: 46 * scale,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                  ?members,
                ],
              ),
            ),
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                standing.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 32 * math.sqrt(scale),
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
              ?members,
            ],
          );
    final onBlock = wins
        ? QuizmoColors.of(context).onMarquee
        : scheme.onSurface;
    return Column(
      key: ValueKey('tv-final-${standing.id}'),
      mainAxisAlignment: MainAxisAlignment.end,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        name,
        const SizedBox(height: QuizmoSpace.sm),
        Container(
          height: const [112.0, 84.0, 64.0][step] * scale,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: wins
                ? QuizmoColors.of(context).marquee
                : scheme.surfaceContainerHigh,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(QuizmoRadius.lg),
            ),
            border: wins
                ? null
                : Border.all(color: scheme.outlineVariant, width: 1.5),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.lg),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '${standing.place}.',
                    style: theme.textTheme.headlineLarge?.copyWith(
                      fontSize: (wins ? 68 : 44) * math.sqrt(scale),
                      color: wins ? onBlock : scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: QuizmoSpace.xl),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${standing.score}',
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontSize: (wins ? 52 : 38) * math.sqrt(scale),
                            color: onBlock,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        TextSpan(
                          text: ' $unit',
                          style: TextStyle(
                            fontSize: 24,
                            color: wins ? onBlock : scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, ProtocolStanding standing, String unit) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Only on a later page or in a tie beyond the podium.
    final wins = standing.place == 1;
    final details = _details(context, standing);
    return Container(
      key: ValueKey('tv-final-${standing.id}'),
      margin: const EdgeInsets.symmetric(vertical: QuizmoSpace.xs),
      padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.xl),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(QuizmoRadius.lg),
        border: Border.all(
          color: wins ? scheme.primary : scheme.outlineVariant,
          width: wins ? 3 : 1.5,
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 110,
            child: Text(
              '${standing.place}.',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: 40,
                color: wins ? scheme.primary : scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  standing.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 34,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
                if (details.isNotEmpty)
                  Text(
                    details.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 22,
                      height: 1.2,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: QuizmoSpace.xl),
          // The number carries the result, the unit only names it.
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '${standing.score}',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontSize: 40,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                TextSpan(
                  text: ' $unit',
                  style: TextStyle(
                    fontSize: 24,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
