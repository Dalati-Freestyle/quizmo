import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'quizmo_theme.dart';

/// The solution of a revealed question, set apart from the answers (#56):
/// a tinted box with a check mark and the heading "Lösung", so it never looks
/// like one more answer in the list below it.
class RevealedSolution extends StatelessWidget {
  const RevealedSolution({required this.label, this.fontSize, super.key});

  /// The solution text, already translated where needed.
  final String label;

  /// Size of the solution text; the theme's title size when `null`.
  final double? fontSize;

  @override
  Widget build(BuildContext context) {
    final colors = QuizmoColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final size = fontSize ?? textTheme.titleMedium?.fontSize ?? 16;
    return Semantics(
      container: true,
      label: context.tr('Lösung: {0}', [label]),
      excludeSemantics: true,
      child: DecoratedBox(
        key: const ValueKey('revealed-solution'),
        decoration: BoxDecoration(
          color: colors.successContainer,
          borderRadius: BorderRadius.circular(QuizmoRadius.md),
          border: Border.all(color: colors.success, width: 2),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: size * 0.75,
            vertical: size * 0.5,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.check_circle, color: colors.success, size: size * 1.4),
              SizedBox(width: size * 0.5),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr('Lösung'),
                      style: TextStyle(
                        fontSize: size * 0.7,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.5,
                        color: colors.onSuccessContainer,
                      ),
                    ),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: size,
                        fontWeight: FontWeight.w800,
                        color: colors.onSuccessContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// How one answer was judged, shown with an icon and a word, never by colour
/// alone.
enum AnswerVerdict {
  correct,
  partial,
  wrong,

  /// Not judged (yet), e.g. while the host grades.
  open;

  /// The verdict of an accuracy between 0 and 1; `null` is [open].
  static AnswerVerdict of(double? accuracy) => switch (accuracy) {
    null => open,
    >= 1 => correct,
    <= 0 => wrong,
    _ => partial,
  };

  IconData get icon => switch (this) {
    correct => Icons.check_circle,
    partial => Icons.adjust,
    wrong => Icons.cancel,
    open => Icons.help_outline,
  };

  String get label => switch (this) {
    correct => 'Richtig',
    partial => 'Teilweise richtig',
    wrong => 'Falsch',
    open => 'Offen',
  };

  Color color(ColorScheme scheme) {
    final colors = scheme.brightness == Brightness.dark
        ? QuizmoColors.dark
        : QuizmoColors.light;
    return switch (this) {
      correct => colors.success,
      partial => colors.warning,
      wrong => scheme.error,
      open => scheme.outline,
    };
  }
}

/// One answer below the solution: verdict icon, name and answer, the own
/// answer of a player highlighted.
class RevealedAnswerRow extends StatelessWidget {
  const RevealedAnswerRow({
    required this.name,
    required this.answer,
    required this.verdict,
    this.own = false,
    this.fontSize = 22,
    super.key,
  });

  final String name;
  final String answer;

  /// `null` hides the icon (results not public yet).
  final AnswerVerdict? verdict;
  final bool own;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final verdict = this.verdict;
    return Semantics(
      container: true,
      label: [
        name,
        answer,
        if (verdict != null) context.tr(verdict.label),
      ].join(', '),
      excludeSemantics: true,
      child: Container(
        margin: const EdgeInsets.only(top: 4),
        padding: EdgeInsets.symmetric(
          horizontal: fontSize * 0.4,
          vertical: fontSize * 0.15,
        ),
        decoration: own
            ? BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(QuizmoRadius.sm),
                // The own answer has an outline too, not only a fill.
                border: Border.all(color: scheme.primary),
              )
            : null,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (verdict != null) ...[
              Tooltip(
                message: context.tr(verdict.label),
                child: Icon(
                  verdict.icon,
                  key: ValueKey('verdict-${verdict.name}'),
                  size: fontSize * 1.1,
                  color: verdict.color(scheme),
                ),
              ),
              SizedBox(width: fontSize * 0.4),
            ],
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '$name: ',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(text: answer),
                  ],
                ),
                style: TextStyle(fontSize: fontSize),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
