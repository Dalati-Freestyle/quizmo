/// Entry screen: host a session or join one.
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../memes/meme_creator_page.dart' deferred as meme_creator;
import '../memes/meme_host.dart' deferred as meme_host;

import '../../backend/server_launcher.dart';
import '../../core/models/models.dart';
import '../player/player_page.dart';
import '../quizmaster/host_dashboard_page.dart' deferred as host_dashboard;
import '../quizmaster/editor/quiz_library_page.dart' deferred as quiz_library;
import '../quizmaster/pool/question_pool_page.dart' deferred as question_pool;
import 'adaptive_layout.dart';
import 'media_store_access.dart';
import 'app_update.dart';
import 'quizmo_logo.dart';
import 'quizmo_theme.dart';
import '../settings/settings_page.dart';
import '../quizmaster/recovery/recovery_gate.dart';

/// Lets the user pick between the quizmaster and the player experience.
///
/// Native hosts listen on the LAN; browser hosts use the same-origin relay.
class RoleSelectionPage extends StatelessWidget {
  /// Creates the role selection screen.
  const RoleSelectionPage({super.key});

  @override
  Widget build(BuildContext context) {
    // The host's main screen: a while later the media no library needs any
    // more are cleaned up (#125). Never on guest-only devices.
    scheduleMediaSweep();
    final theme = Theme.of(context);
    final isWide = formFactorOf(context).isWide;

    final saved = SavedGame.maybeOf(context);

    final cards = <Widget>[
      _RoleCard(
        icon: Icons.record_voice_over_outlined,
        title: context.tr("Host a quiz"),
        description: kIsWeb
            ? context.tr(
                "Host an internet game on this website. Quizzes are saved in this browser. Keep the host tab open during play.",
              )
            : embeddedServerSupported
            ? context.tr(
                "Run the quiz from this device. Players join over your Wi-Fi in any browser.",
              )
            : context.tr("Hosting is unavailable on this platform."),
        actionLabel: context.tr("Open quizmaster dashboard"),
        enabled: embeddedServerSupported,
        primary: true,
        onPressed: () => _chooseQuizAndHost(context),
      ),
      _RoleCard(
        icon: Icons.sports_esports,
        title: context.tr("Join as player"),
        description: context.tr(
          "Find a host on your network, pick a team and play. Your buzzer stays fair on slow Wi-Fi.",
        ),
        actionLabel: context.tr("Open player view"),
        enabled: true,
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const PlayerPage())),
      ),
    ];

    final hero = Column(
      crossAxisAlignment: isWide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        const QuizmoLogo(size: 64),
        const SizedBox(height: QuizmoSpace.xl),
        // The name never wraps: it shrinks on a narrow column instead.
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: isWide
              ? AlignmentDirectional.centerStart
              : Alignment.center,
          child: Text(
            'Quizmo',
            maxLines: 1,
            softWrap: false,
            style: theme.textTheme.displayLarge?.copyWith(
              fontSize: isWide ? 96 : 64,
              height: 1,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        const SizedBox(height: QuizmoSpace.md),
        SizedBox(width: isWide ? 360 : 220, child: const MarqueeLights()),
        const SizedBox(height: QuizmoSpace.lg),
        Text(
          context.tr("Local-first, multi-device quiz platform"),
          textAlign: isWide ? TextAlign.start : TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w400,
          ),
        ),
      ],
    );

    final toolStyle = OutlinedButton.styleFrom(
      minimumSize: const Size.fromHeight(48),
    );
    final tools = <Widget>[
      OutlinedButton.icon(
        style: toolStyle,
        key: const ValueKey('open-meme-creator'),
        onPressed: () => _openMemeCreator(context),
        icon: const Icon(Icons.add_reaction_outlined),
        label: Text(context.tr("Meme erstellen")),
      ),
      OutlinedButton.icon(
        style: toolStyle,
        onPressed: () => _openQuizLibrary(context),
        icon: const Icon(Icons.library_books_outlined),
        label: Text(context.tr("Manage quiz library")),
      ),
      // The question pool is its own place (#4), next to the
      // library instead of inside it.
      OutlinedButton.icon(
        style: toolStyle,
        key: const ValueKey('open-question-pool'),
        onPressed: () => _openQuestionPool(context),
        icon: const Icon(Icons.inventory_2_outlined),
        label: Text(context.tr("Fragenpool")),
      ),
    ];

    final footer = Column(
      crossAxisAlignment: isWide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          kIsWeb
              ? context.tr(
                  "Create quizzes here or join with the invitation link from your host.",
                )
              : context.tr(
                  "Tip: to try it alone, host here and join from two browser tabs.",
                ),
          textAlign: isWide ? TextAlign.start : TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.outline,
          ),
        ),
        if (kIsWeb) ...[
          const SizedBox(height: QuizmoSpace.sm),
          const AppDownloadLink(),
        ],
      ],
    );

    final actions = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // A game that was left waits here instead of barring the menu.
        if (saved != null) ...[
          FilledButton.tonalIcon(
            key: const ValueKey('open-saved-game'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: saved.open,
            icon: const Icon(Icons.restore),
            label: Text(
              saved.name == null
                  ? context.tr('Gespeichertes Spiel')
                  : context.tr('Gespeichertes Spiel: {0}', [saved.name]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: QuizmoSpace.lg),
        ],
        _Reveal(order: 1, child: cards[0]),
        const SizedBox(height: QuizmoSpace.lg),
        _Reveal(order: 2, child: cards[1]),
        const SizedBox(height: QuizmoSpace.lg),
        _Reveal(
          order: 3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (index, tool) in tools.indexed) ...[
                if (index > 0) const SizedBox(height: QuizmoSpace.sm),
                tool,
              ],
            ],
          ),
        ),
      ],
    );

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        actions: const [SettingsButton()],
      ),
      body: QuizmoBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(QuizmoSpace.xl),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: isWide ? 1040 : 520),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!kIsWeb) const UpdateBanner(),
                    if (isWide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            flex: 5,
                            child: _Reveal(
                              order: 0,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  hero,
                                  const SizedBox(height: QuizmoSpace.xxl),
                                  footer,
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: QuizmoSpace.xxxl),
                          Expanded(flex: 6, child: actions),
                        ],
                      )
                    else ...[
                      _Reveal(order: 0, child: hero),
                      const SizedBox(height: QuizmoSpace.xxl),
                      actions,
                      const SizedBox(height: QuizmoSpace.xl),
                      footer,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Only one game is kept: an older one is continued or discarded before a
  /// new one starts. Whether a new one may start now.
  Future<bool> _settleSavedGame(BuildContext context) async {
    final saved = SavedGame.maybeOf(context);
    if (saved == null) return true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Es gibt noch ein gespeichertes Spiel')),
        content: Text(
          context.tr(
            'Bevor du ein neues Spiel veranstaltest, setze das gespeicherte fort oder verwirf es.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr('Cancel')),
          ),
          TextButton(
            key: const ValueKey('saved-game-discard'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('Discard')),
          ),
          FilledButton(
            key: const ValueKey('saved-game-open'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('Ansehen')),
          ),
        ],
      ),
    );
    if (discard == false) saved.open();
    return discard == true && await saved.discard();
  }

  Future<void> _chooseQuizAndHost(BuildContext context) async {
    if (!await _settleSavedGame(context)) return;
    if (!context.mounted) return;
    final chosen = await _openQuizLibrary(context, selectForHosting: true);
    if (!context.mounted || chosen == null) return;
    // A Meme-Party needs its sets on this device (#116).
    await meme_host.loadLibrary();
    if (!context.mounted) return;
    final quiz = await meme_host.prepareMemeHosting(context, chosen);
    if (!context.mounted || quiz == null) return;
    await host_dashboard.loadLibrary();
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => host_dashboard.HostDashboardPage(quiz: quiz),
      ),
    );
    if (context.mounted) await RecoveryGate.reload(context);
  }

  /// A single meme without a party (#206).
  Future<void> _openMemeCreator(BuildContext context) async {
    await meme_creator.loadLibrary();
    if (!context.mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => meme_creator.memeCreator()),
    );
  }

  Future<void> _openQuestionPool(BuildContext context) async {
    await question_pool.loadLibrary();
    if (!context.mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => question_pool.QuestionPoolPage()),
    );
  }

  Future<Quiz?> _openQuizLibrary(
    BuildContext context, {
    bool selectForHosting = false,
  }) async {
    await quiz_library.loadLibrary();
    if (!context.mounted) return null;
    return Navigator.of(context).push<Quiz>(
      MaterialPageRoute<Quiz>(
        builder: (_) =>
            quiz_library.QuizLibraryPage(selectForHosting: selectForHosting),
      ),
    );
  }
}

/// One step of the page-load reveal: fades and rises into place, later for
/// a higher [order]. Stands still when the device asks for reduced motion.
class _Reveal extends StatelessWidget {
  const _Reveal({required this.order, required this.child});

  final int order;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (QuizmoMotion.reduced(context)) return child;
    const step = 70;
    final total = QuizmoMotion.slow.inMilliseconds + order * step;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      curve: Interval(order * step / total, 1, curve: QuizmoMotion.enter),
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, 16 * (1 - value)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.actionLabel,
    required this.enabled,
    required this.onPressed,
    this.primary = false,
  });

  final IconData icon;
  final String title;
  final String description;
  final String actionLabel;
  final bool enabled;
  final VoidCallback onPressed;

  /// Whether this is the main path of the screen (filled action).
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: primary
                        ? scheme.tertiaryContainer
                        : scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(QuizmoRadius.md),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(QuizmoSpace.md),
                    child: Icon(
                      icon,
                      color: primary
                          ? scheme.onTertiaryContainer
                          : scheme.onPrimaryContainer,
                    ),
                  ),
                ),
                const SizedBox(width: QuizmoSpace.lg),
                Expanded(
                  child: Text(title, style: theme.textTheme.headlineSmall),
                ),
              ],
            ),
            const SizedBox(height: QuizmoSpace.md),
            Text(
              description,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            const SizedBox(height: QuizmoSpace.lg),
            if (primary)
              FilledButton(
                onPressed: enabled ? onPressed : null,
                child: Text(actionLabel),
              )
            else
              FilledButton.tonal(
                onPressed: enabled ? onPressed : null,
                child: Text(actionLabel),
              ),
          ],
        ),
      ),
    );
  }
}
