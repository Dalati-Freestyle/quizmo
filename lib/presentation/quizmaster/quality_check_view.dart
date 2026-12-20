/// The quality check of a quiz (#5) as the host sees it: the list of
/// findings, the panel of the editor and the gate before a hosted game.
///
/// The rules are pure Dart (`core/engine/quiz_quality.dart`); this file only
/// shows the result and tells the caller which part of the quiz to open.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/engine/quiz_quality.dart';
import '../../core/models/models.dart';
import '../common/adaptive_layout.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../memes/meme_library_access.dart';
import '../memes/meme_server_access.dart';

/// The meme sets this device can play (its library plus the sets of its
/// server), or `null` while the library is not loaded: then the check skips
/// the rules that need them.
List<MemeSetFacts>? knownMemeSetFacts() {
  final library = MemeLibraryAccess.instance.library.value;
  if (library == null) return null;
  final local = {for (final set in library.sets.values) set.id};
  return [
    for (final set in library.sets.values)
      MemeSetFacts(id: set.id, templates: library.imagesOf(set).length),
    for (final set in MemeServerAccess.instance.catalog.value)
      if (!local.contains(set.id))
        MemeSetFacts(id: set.id, templates: set.count),
  ];
}

/// Runs the quality check for [quiz] with what this device knows.
QualityReport runQualityCheck(Quiz quiz) =>
    checkQuizQuality(quiz, memeSets: knownMemeSetFacts());

/// Names the place [part] of [quiz] in the words of the editor.
String qualityPartLabel(BuildContext context, Quiz quiz, QuizPart part) =>
    switch (part) {
      QuizDetailsPart() => context.tr('Quiz details'),
      QuizFormatPart() => context.tr('Spielregeln: {0}', [
        context.tr(quiz.format.label),
      ]),
      QuizTeamsPart() => context.tr('Teams'),
      QuizQuestionsPart() => context.tr('Questions'),
      QuizQuestionPart(:final questionId) => switch (quiz.questions.indexWhere(
        (question) => question.id == questionId,
      )) {
        -1 => context.tr('Questions'),
        final index => context.tr('Frage {0}: {1}', [
          index + 1,
          switch (markdownToPlain(quiz.questions[index].prompt).trim()) {
            '' => context.tr('Untitled question'),
            final prompt => prompt,
          },
        ]),
      },
      QuizSlidesPart() => context.tr('Zwischenfolien'),
      QuizJokersPart() => context.tr('Joker'),
      QuizDesignPart() => context.tr('Erscheinungsbild'),
    };

/// The findings of [report], errors first. Every entry names its severity in
/// words and with an icon (never by colour alone), explains the problem and
/// names the affected place; with [onOpen] it is a button that leads there.
class QualityFindingList extends StatelessWidget {
  /// Creates the list.
  const QualityFindingList({
    required this.quiz,
    required this.report,
    this.onOpen,
    super.key,
  });

  /// The checked quiz (for the names of the affected places).
  final Quiz quiz;

  /// The result to show.
  final QualityReport report;

  /// Opens the place a finding points to.
  final ValueChanged<QualityFinding>? onOpen;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (index, finding) in report.findings.indexed)
        _FindingTile(
          key: ValueKey('quality-finding-$index'),
          quiz: quiz,
          finding: finding,
          onOpen: onOpen == null ? null : () => onOpen!(finding),
        ),
    ],
  );
}

class _FindingTile extends StatelessWidget {
  const _FindingTile({
    required this.quiz,
    required this.finding,
    required this.onOpen,
    super.key,
  });

  final Quiz quiz;
  final QualityFinding finding;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    final (icon, color, severity) = switch (finding.severity) {
      QualitySeverity.error => (
        Icons.error_outline,
        scheme.error,
        context.tr('Fehler'),
      ),
      QualitySeverity.warning => (
        Icons.warning_amber_rounded,
        colors.warning,
        context.tr('Hinweis'),
      ),
    };
    final place = qualityPartLabel(context, quiz, finding.part);
    final message = context.tr(finding.message, finding.arguments);
    final content = Padding(
      padding: const EdgeInsets.symmetric(
        vertical: QuizmoSpace.sm,
        horizontal: QuizmoSpace.xs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Icon(icon, size: 20, color: color)),
          const SizedBox(width: QuizmoSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$severity · $place',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          if (onOpen != null) ...[
            const SizedBox(width: QuizmoSpace.sm),
            ExcludeSemantics(
              child: Icon(Icons.chevron_right, color: scheme.outline),
            ),
          ],
        ],
      ),
    );
    if (onOpen == null) return content;
    return Semantics(
      button: true,
      hint: context.tr('Öffnet die betroffene Stelle im Editor'),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(QuizmoRadius.sm),
          onTap: onOpen,
          child: content,
        ),
      ),
    );
  }
}

/// "Fehler: 1 · Hinweise: 2", or that nothing was found.
class _QualitySummary extends StatelessWidget {
  const _QualitySummary({required this.report});

  final QualityReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = QuizmoColors.of(context);
    final errors = report.errors.length;
    final warnings = report.warnings.length;
    final (icon, color, text) = report.isClean
        ? (
            Icons.check_circle_outline,
            colors.success,
            context.tr(
              'Keine Probleme gefunden. Das Quiz kann gestartet werden.',
            ),
          )
        : errors > 0
        ? (
            Icons.error_outline,
            theme.colorScheme.error,
            context.tr(
              'Fehler: {0} · Hinweise: {1}. Fehler verhindern den Start und müssen behoben werden.',
              [errors, warnings],
            ),
          )
        : (
            Icons.warning_amber_rounded,
            colors.warning,
            context.tr(
              'Hinweise: {0}. Das Quiz kann gestartet werden; die Hinweise werden vor dem Start noch einmal gezeigt.',
              [warnings],
            ),
          );
    return Semantics(
      liveRegion: true,
      container: true,
      child: Row(
        key: const ValueKey('quality-summary'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Icon(icon, size: 20, color: color)),
          const SizedBox(width: QuizmoSpace.md),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

/// The result of the quality check inside the quiz editor.
///
/// It shows the quiz as it was when the check ran; [outdated] says that the
/// draft changed since, and [onRerun] checks the current draft again. Nothing
/// here changes the draft.
class QualityCheckPanel extends StatelessWidget {
  /// Creates the panel.
  const QualityCheckPanel({
    required this.quiz,
    required this.report,
    required this.outdated,
    required this.onRerun,
    required this.onClose,
    required this.onOpen,
    super.key,
  });

  /// The quiz the check ran on.
  final Quiz quiz;

  /// Its result.
  final QualityReport report;

  /// Whether the draft changed after the check.
  final bool outdated;

  /// Checks the current draft again.
  final VoidCallback onRerun;

  /// Hides the panel.
  final VoidCallback onClose;

  /// Opens the place a finding points to.
  final ValueChanged<QualityFinding> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return PanelCard(
      key: const ValueKey('quality-panel'),
      title: context.tr('Qualitätsprüfung'),
      icon: Icons.fact_check_outlined,
      trailing: IconButton(
        key: const ValueKey('quality-close'),
        tooltip: context.tr('Schließen'),
        onPressed: onClose,
        icon: const Icon(Icons.close),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _QualitySummary(report: report),
          if (report.findings.isNotEmpty) ...[
            const SizedBox(height: QuizmoSpace.sm),
            const Divider(),
            QualityFindingList(quiz: quiz, report: report, onOpen: onOpen),
            const Divider(),
          ],
          const SizedBox(height: QuizmoSpace.sm),
          if (outdated)
            Padding(
              padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
              child: Row(
                key: const ValueKey('quality-outdated'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      Icons.update,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(
                    child: Text(
                      context.tr(
                        'Das Quiz wurde seit dieser Prüfung geändert. Prüfe erneut, um den aktuellen Stand zu sehen.',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.tonalIcon(
              key: const ValueKey('quality-rerun'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: onRerun,
              icon: const Icon(Icons.refresh),
              label: Text(context.tr('Erneut prüfen')),
            ),
          ),
        ],
      ),
    );
  }
}

/// What the host decided at the start gate.
final class QualityGateChoice {
  const QualityGateChoice._({required this.start, this.fix});

  /// Start the game (nothing found, or the warnings were confirmed).
  static const proceed = QualityGateChoice._(start: true);

  /// Do not start.
  static const cancel = QualityGateChoice._(start: false);

  /// Do not start; open [part] in the editor instead.
  const QualityGateChoice.fix(QuizPart part) : this._(start: false, fix: part);

  /// Whether the game may start.
  final bool start;

  /// The part of the quiz to open in the editor, if the host asked for it.
  final QuizPart? fix;
}

/// The gate before a hosted game: checks [quiz] and, when something was
/// found, shows it. Blocking errors offer no way to start; warnings can be
/// confirmed ("Trotzdem starten"). A quiz without findings starts at once.
Future<QualityGateChoice> confirmQuizStart(
  BuildContext context,
  Quiz quiz,
) async {
  if (quiz.format is MemeFormat) {
    // The sets a party plays live in the meme library (and on the server
    // of a hosted website); without them the check simply knows less.
    try {
      await MemeLibraryAccess.instance.load();
      await MemeServerAccess.instance.loadCatalog();
    } on Object {
      // Hosting itself reports a library that cannot be read.
    }
    if (!context.mounted) return QualityGateChoice.cancel;
  }
  final report = runQualityCheck(quiz);
  if (report.isClean) return QualityGateChoice.proceed;
  final choice = await showDialog<QualityGateChoice>(
    context: context,
    builder: (_) => _QualityGateDialog(quiz: quiz, report: report),
  );
  return choice ?? QualityGateChoice.cancel;
}

class _QualityGateDialog extends StatelessWidget {
  const _QualityGateDialog({required this.quiz, required this.report});

  final Quiz quiz;
  final QualityReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final blocked = !report.canStart;
    return AlertDialog(
      key: const ValueKey('quality-gate'),
      title: Text(
        blocked
            ? context.tr('Start nicht möglich')
            : context.tr('Vor dem Start prüfen'),
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                blocked
                    ? context.tr(
                        'Die Qualitätsprüfung von „{0}“ hat Fehler gefunden (Fehler: {1} · Hinweise: {2}). Behebe die Fehler im Editor, dann kann das Quiz starten.',
                        [
                          quiz.name,
                          report.errors.length,
                          report.warnings.length,
                        ],
                      )
                    : context.tr(
                        'Die Qualitätsprüfung von „{0}“ hat Hinweise gefunden (Hinweise: {1}). Du kannst sie im Editor beheben oder das Quiz trotzdem starten.',
                        [quiz.name, report.warnings.length],
                      ),
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: QuizmoSpace.sm),
              const Divider(),
              QualityFindingList(
                quiz: quiz,
                report: report,
                onOpen: (finding) =>
                    Navigator.of(context)
                        .pop(QualityGateChoice.fix(finding.part)),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('quality-gate-cancel'),
          onPressed: () => Navigator.of(context).pop(QualityGateChoice.cancel),
          child: Text(context.tr('Abbrechen')),
        ),
        if (blocked)
          FilledButton(
            key: const ValueKey('quality-gate-fix'),
            onPressed: () =>
                Navigator.of(context)
                    .pop(QualityGateChoice.fix(report.errors.first.part)),
            child: Text(context.tr('Im Editor beheben')),
          )
        else
          FilledButton(
            key: const ValueKey('quality-gate-start'),
            onPressed: () =>
                Navigator.of(context).pop(QualityGateChoice.proceed),
            child: Text(context.tr('Trotzdem starten')),
          ),
      ],
    );
  }
}
