/// The question text on the TV: always complete, never cut off.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/markdown_text.dart';
import '../common/quiz_markdown.dart';

/// Shows [prompt] in the space of [lines] lines of [style]. A longer text
/// (e.g. a list of items) gets a smaller type size instead of being cut off;
/// the canvas cannot scroll.
class TvPrompt extends StatefulWidget {
  const TvPrompt({
    required this.prompt,
    required this.lines,
    required this.style,
    super.key,
  });

  final String prompt;
  final int lines;
  final TextStyle? style;

  /// The smallest type size the TV uses for text.
  static const double minFontSize = 22;

  @override
  State<TvPrompt> createState() => _TvPromptState();
}

class _TvPromptState extends State<TvPrompt> {
  /// The size found last and what it was measured for: every snapshot of a
  /// round builds the same question again (#216).
  Object? _measuredFor;
  double _measuredSize = 0;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_measureAgain);
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_measureAgain);
    super.dispose();
  }

  /// A font arrived (the browser loads some later): lines may break anew.
  void _measureAgain() {
    if (mounted) setState(() => _measuredFor = null);
  }

  @override
  Widget build(BuildContext context) {
    final TvPrompt(:prompt, :lines, :style) = widget;
    const minFontSize = TvPrompt.minFontSize;
    final base = DefaultTextStyle.of(context).style.merge(style);
    final maxSize = base.fontSize ?? 48;
    final lineHeight = base.height ?? 1.15;
    final maxHeight = lines * maxSize * lineHeight;
    final plain = markdownToPlain(prompt);
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        var size = maxSize;
        final measuring = (plain, base, lines, width, direction, scaler);
        if (width.isFinite && measuring == _measuredFor) {
          size = _measuredSize;
        } else if (width.isFinite) {
          // The largest size whose wrapped text fits into the reserved space.
          while (size > minFontSize) {
            final painter = TextPainter(
              text: TextSpan(
                text: plain,
                style: base.copyWith(fontSize: size),
              ),
              textDirection: direction,
              textScaler: scaler,
            )..layout(maxWidth: width);
            final fits = painter.height <= maxHeight;
            painter.dispose();
            if (fits) break;
            size = (size - 2).clamp(minFontSize, maxSize);
          }
          _measuredFor = measuring;
          _measuredSize = size;
        }
        final text = QuizMarkdown(
          prompt,
          style: style?.copyWith(fontSize: size),
        );
        if (!width.isFinite) return text;
        // Safety net (Markdown emphasis is a little wider than the plain
        // text measured above): scale down, never clip.
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, child: text),
          ),
        );
      },
    );
  }
}
