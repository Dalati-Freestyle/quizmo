/// The picture of an `ImagePinQuestion` (#99) with marks and target areas,
/// shared by players, TV, host and preview.
library;

import 'package:material_ui/material_ui.dart';

import 'quizmo_theme.dart';
import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import 'host_clock.dart';
import 'question_media_view.dart';

/// A spot shown on the picture.
class PinMark {
  const PinMark({
    required this.x,
    required this.y,
    required this.color,
    this.label = '',
  });

  final double x;
  final double y;
  final Color color;

  /// Short text next to the mark (name of a player or team).
  final String label;
}

/// The picture with [marks], [areas] (after the reveal) and, with [onTap],
/// a tap that reports the spot in picture coordinates (0–1).
class PinPicture extends StatelessWidget {
  const PinPicture({
    required this.question,
    this.baseUri,
    this.marks = const [],
    this.areas = const [],
    this.onTap,
    this.maxHeight,
    this.markSize = 28,
    this.fontSize = 13,
    this.revealRound,
    super.key,
  });

  /// The round on stage, for a picture that is uncovered step by step.
  final RoundState? revealRound;

  final ImagePinQuestion question;
  final Uri? baseUri;
  final List<PinMark> marks;
  final List<PinArea> areas;
  final void Function(double x, double y)? onTap;
  final double? maxHeight;
  final double markSize;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final round = revealRound;
    if (round != null && question.pictureReveal != null) {
      return PictureRevealBuilder(
        round: round,
        builder: (context, picture) => _build(context, picture),
      );
    }
    return _build(context, question.picture);
  }

  Widget _build(BuildContext context, ImageAttachment? image) {
    if (image == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return LoadedImage(
      image: image,
      baseUri: baseUri,
      builder: (context, picture, ratio) => LayoutBuilder(
        builder: (context, constraints) {
          var width = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : 600.0;
          final limit = maxHeight ?? constraints.maxHeight;
          if (limit.isFinite && width / ratio > limit) width = limit * ratio;
          final height = width / ratio;
          return Center(
            child: SizedBox(
              width: width,
              height: height,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: onTap == null
                    ? null
                    : (details) => onTap!(
                        (details.localPosition.dx / width).clamp(0.0, 1.0),
                        (details.localPosition.dy / height).clamp(0.0, 1.0),
                      ),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(child: picture),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _AreaPainter(areas, scheme.tertiary),
                        ),
                      ),
                    ),
                    for (final mark in marks)
                      Positioned(
                        left: mark.x * width - markSize / 2,
                        top: mark.y * height - markSize,
                        child: IgnorePointer(
                          child: Semantics(
                            label: [
                              mark.label,
                              pinSpotLabel(mark.x, mark.y),
                            ].where((part) => part.isNotEmpty).join(' '),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.location_on,
                                  size: markSize,
                                  color: mark.color,
                                  shadows: const [
                                    Shadow(color: Colors.white, blurRadius: 4),
                                  ],
                                ),
                                if (mark.label.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    color: Colors.white.withValues(alpha: 0.85),
                                    child: Text(
                                      mark.label,
                                      style: TextStyle(
                                        fontSize: fontSize,
                                        color: Colors.black,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AreaPainter extends CustomPainter {
  _AreaPainter(this.areas, this.color);

  final List<PinArea> areas;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = color.withValues(alpha: 0.25);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    final outline = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    for (final area in areas) {
      final rect = Rect.fromLTRB(
        area.left * size.width,
        area.top * size.height,
        area.right * size.width,
        area.bottom * size.height,
      );
      switch (area.shape) {
        case PinShape.rectangle:
          canvas
            ..drawRect(rect, outline)
            ..drawRect(rect, fill)
            ..drawRect(rect, stroke);
        case PinShape.ellipse:
          canvas
            ..drawOval(rect, outline)
            ..drawOval(rect, fill)
            ..drawOval(rect, stroke);
      }
    }
  }

  @override
  bool shouldRepaint(_AreaPainter old) =>
      old.areas != areas || old.color != color;
}

/// Every spot of the round on stage with its distance to the nearest target
/// area (0 inside), nearest first.
List<({String playerId, ImagePinAnswer answer, double distance})> pinGuesses(
  GameState game,
  ImagePinQuestion question,
) => [
  for (final answer in game.round.answers.values)
    if (answer case final ImagePinAnswer guess)
      if (question.distanceOf(guess) case final distance?)
        (playerId: guess.playerId, answer: guess, distance: distance),
]..sort((a, b) => a.distance.compareTo(b.distance));

/// The solution of a picture question: target areas, every spot with name or
/// team colour, and a list of hits and distances.
class ImagePinResultView extends StatelessWidget {
  const ImagePinResultView({
    required this.game,
    required this.question,
    this.baseUri,
    this.large = false,
    this.maxRows = 8,
    super.key,
  });

  final GameState game;
  final ImagePinQuestion question;
  final Uri? baseUri;
  final bool large;
  final int maxRows;

  @override
  Widget build(BuildContext context) {
    final guesses = pinGuesses(game, question);
    final palette = Theme.of(context).colorScheme;
    Color colorOf(String playerId) =>
        switch (game.teams[game.players[playerId]?.teamId]) {
          final team? => paintedTeamColor(context, team.colorValue),
          null => palette.primary,
        };
    String nameOf(String playerId) {
      final player = game.players[playerId];
      final team = game.teams[player?.teamId];
      return team != null && game.sharesTeamAnswers
          ? team.name
          : player?.name ?? playerId;
    }

    final fontSize = large ? 24.0 : 14.0;
    final picture = PinPicture(
      key: ValueKey('pin-result-${question.id}'),
      question: question,
      baseUri: baseUri,
      areas: question.areas ?? const [],
      markSize: large ? 44 : 28,
      fontSize: large ? 20 : 12,
      maxHeight: large ? null : MediaQuery.sizeOf(context).height * 0.5,
      marks: [
        for (final guess in guesses)
          PinMark(
            x: guess.answer.x,
            y: guess.answer.y,
            color: colorOf(guess.playerId),
            label: nameOf(guess.playerId),
          ),
      ],
    );
    final list = Column(
      key: const ValueKey('pin-distances'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, guess) in guesses.take(maxRows).indexed)
          Text(
            '${index + 1}. ${nameOf(guess.playerId)}: ${guess.distance <= 0 ? context.tr('Treffer') : context.tr('{0} % daneben', [(guess.distance * 100).round()])}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: fontSize,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        if (guesses.length > maxRows)
          Text(
            '… +${guesses.length - maxRows}',
            style: TextStyle(
              fontSize: fontSize,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );
    if (large) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 3, child: picture),
          const SizedBox(width: 24),
          Expanded(flex: 2, child: SingleChildScrollView(child: list)),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [picture, const SizedBox(height: 8), list],
    );
  }
}
