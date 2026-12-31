/// The remote control of a co-host (#98): a phone that runs the game while the
/// quizmaster walks around. Big buttons in the thumb zone; the moderation
/// card shows question, solution and notes of the host.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../../backend/server_launcher.dart' show defaultServerPort;
import '../../core/engine/co_host.dart';
import '../../core/engine/quiz_engine_event.dart' show TvMediaAction;
import '../../core/models/models.dart';
import '../../core/net/quiz_client.dart';
import '../../core/net/room_keys.dart';
import '../../core/net/sealed_channel.dart'
    show kRoomCodeNeeded, kRoomCodeWrong;
import '../../core/net/session_uri.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../room_code/room_code_actions.dart';

class CoHostPage extends StatefulWidget {
  const CoHostPage({
    required this.token,
    this.launchUri,
    this.clientFactory,
    super.key,
  });

  final String token;
  final Uri? launchUri;
  final QuizClient Function(Uri)? clientFactory;

  @override
  State<CoHostPage> createState() => _CoHostPageState();
}

class _CoHostPageState extends State<CoHostPage> {
  QuizClient? _client;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  GameState? _game;
  String? _notice;
  String? _error;
  bool _connecting = true;

  /// The room is encrypted and this device has no room code (#228).
  bool _needsRoomCode = false;
  final Map<String, bool> _grades = {};
  var _requests = 0;

  Uri get _host {
    final launch = widget.launchUri ?? Uri.base;
    return kIsWeb
        ? sessionUri(launch)
        : Uri.parse('http://127.0.0.1:$defaultServerPort');
  }

  @override
  void initState() {
    super.initState();
    unawaited(_connect());
  }

  Future<void> _connect() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    await _client?.dispose();
    final client = (widget.clientFactory ?? (uri) => QuizClient(baseUri: uri))(
      _host,
    );
    _client = client;
    setState(() {
      _connecting = true;
      _error = null;
      _needsRoomCode = false;
    });
    _subscriptions
      ..add(
        client.coHostSnapshots.listen((message) {
          if (!mounted) return;
          setState(() {
            if (message.game.round.startedAtHostMicros !=
                _game?.round.startedAtHostMicros) {
              _grades.clear();
            }
            _game = message.game;
            _notice = message.notice;
          });
        }),
      )
      ..add(
        client.errors.listen((error) {
          if (mounted) setState(() => _error = error.message);
        }),
      );
    try {
      await client.coHost(token: widget.token);
      if (mounted) setState(() => _connecting = false);
    } on Object catch (error) {
      final code = error is JoinRejectedException ? error.code : null;
      if (code == kRoomCodeWrong) await RoomKeys.forget(_host);
      if (mounted) {
        setState(() {
          _connecting = false;
          _needsRoomCode = code == kRoomCodeNeeded || code == kRoomCodeWrong;
          _error = error is JoinRejectedException ? error.message : '$error';
        });
      }
    }
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_client?.dispose());
    super.dispose();
  }

  void _send(CoHostCommand command) => _client?.sendCoHost(command);

  @override
  Widget build(BuildContext context) {
    final game = _game;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (game == null) {
      // Waiting for the host: the stage light, one message, one way out.
      return Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: Text(context.tr('Co-Host')),
        ),
        body: QuizmoBackdrop(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Padding(
                  padding: const EdgeInsets.all(QuizmoSpace.xl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_error case final error?) ...[
                        Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: scheme.errorContainer,
                              shape: BoxShape.circle,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(QuizmoSpace.lg),
                              child: Icon(
                                Icons.wifi_off,
                                size: 40,
                                color: scheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: QuizmoSpace.xl),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            context.tr(error),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        const SizedBox(height: QuizmoSpace.xl),
                        if (_needsRoomCode) ...[
                          SizedBox(
                            height: 56,
                            child: FilledButton.icon(
                              key: const ValueKey('enter-room-code'),
                              onPressed: () async {
                                final entered = await enterRoomCode(
                                  context,
                                  room: _host,
                                );
                                if (entered != null && mounted) {
                                  unawaited(_connect());
                                }
                              },
                              icon: const Icon(Icons.qr_code_2),
                              label: Text(context.tr('Raum-Code einfügen')),
                            ),
                          ),
                          const SizedBox(height: QuizmoSpace.md),
                        ],
                        SizedBox(
                          height: 56,
                          child: FilledButton.icon(
                            onPressed: _connecting ? null : _connect,
                            icon: const Icon(Icons.refresh),
                            label: Text(context.tr('Erneut verbinden')),
                          ),
                        ),
                      ] else ...[
                        const Center(child: CircularProgressIndicator()),
                        const SizedBox(height: QuizmoSpace.xl),
                        Text(
                          context.tr('Verbindung wird hergestellt …'),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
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
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Co-Host'))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _ModerationCard(game: game, notice: _notice),
                ),
                _Controls(
                  game: game,
                  rights: _client?.coHostRights ?? CoHostRights.flow,
                  grades: _grades,
                  onGrade: (playerId, correct) =>
                      setState(() => _grades[playerId] = correct),
                  onSend: _send,
                  nextRequestId: () =>
                      'cohost-${DateTime.now().microsecondsSinceEpoch}-${_requests++}',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The phase of the round, readable at a glance: icon, words and a fill.
class _StatusBand extends StatelessWidget {
  const _StatusBand({
    required this.status,
    required this.answers,
    this.betting = false,
  });

  final RoundStatus status;

  /// Number of answers, `null` between the questions.
  final int? answers;

  /// Pokerchips: the teams still place their stakes.
  final bool betting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    // Amber only while the answers run: the room is busy.
    final (icon, fill, ink) = switch (status) {
      RoundStatus.idle => (
        Icons.hourglass_empty,
        scheme.surfaceContainerHigh,
        scheme.onSurface,
      ),
      RoundStatus.acceptingAnswers => (
        Icons.edit_note,
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      RoundStatus.locked => (
        Icons.lock_outline,
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      RoundStatus.revealed => (
        Icons.visibility_outlined,
        colors.successContainer,
        colors.onSuccessContainer,
      ),
    };
    return Semantics(
      liveRegion: true,
      container: true,
      child: AnimatedContainer(
        duration: QuizmoMotion.of(context, QuizmoMotion.base),
        padding: const EdgeInsets.symmetric(
          horizontal: QuizmoSpace.lg,
          vertical: QuizmoSpace.md,
        ),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(QuizmoRadius.lg),
        ),
        child: Row(
          children: [
            Icon(icon, color: ink),
            const SizedBox(width: QuizmoSpace.md),
            Expanded(
              child: Text(
                switch (status) {
                  RoundStatus.idle => context.tr('Zwischen den Fragen'),
                  RoundStatus.acceptingAnswers => context.tr(
                    betting ? 'Einsatzphase' : 'Antworten offen',
                  ),
                  RoundStatus.locked => context.tr('Antworten geschlossen'),
                  RoundStatus.revealed => context.tr('Lösung gezeigt'),
                },
                style: theme.textTheme.titleMedium?.copyWith(
                  color: ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (answers case final count?) ...[
              const SizedBox(width: QuizmoSpace.md),
              Text(
                '$count' == '1'
                    ? context.tr('1 Antwort')
                    : context.tr('{0} Antworten', [count]),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: ink,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A fact of the moderation card with its icon (solution, note).
class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.text, this.strong = false});

  final IconData icon;
  final String text;

  /// The solution: what the co-host reads out.
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            icon,
            size: 20,
            color: strong ? scheme.primary : scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: QuizmoSpace.md),
        Expanded(
          child: Text(
            text,
            style: strong
                ? theme.textTheme.titleMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                  )
                : theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
          ),
        ),
      ],
    );
  }
}

/// Question, solution and notes of the host, for the co-host only.
class _ModerationCard extends StatelessWidget {
  const _ModerationCard({required this.game, this.notice});

  final GameState game;
  final String? notice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final round = game.round;
    final question = round.question;
    final next = game.nextPendingQuestion;
    return ListView(
      padding: const EdgeInsets.all(QuizmoSpace.lg),
      children: [
        _StatusBand(
          status: round.status,
          betting: game.poker?.betting ?? false,
          answers: question == null || (game.poker?.betting ?? false)
              ? null
              : round.answers.length,
        ),
        if (question != null) ...[
          const SizedBox(height: QuizmoSpace.xl),
          Text(
            markdownToPlain(question.prompt),
            style: theme.textTheme.headlineSmall,
          ),
          if (round.activePlayerId case final id?) ...[
            const SizedBox(height: QuizmoSpace.lg),
            // Somebody waits for a verdict: the room must not miss it.
            Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.all(QuizmoSpace.md),
                decoration: BoxDecoration(
                  color: scheme.tertiary,
                  borderRadius: BorderRadius.circular(QuizmoRadius.md),
                ),
                child: Row(
                  children: [
                    Icon(Icons.notifications_active, color: scheme.onTertiary),
                    const SizedBox(width: QuizmoSpace.md),
                    Expanded(
                      child: Text(
                        context.tr('Am Buzzer: {0}', [
                          game.players[id]?.name ?? id,
                        ]),
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: scheme.onTertiary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: QuizmoSpace.lg),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(QuizmoSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Fact(
                    icon: Icons.key_outlined,
                    strong: true,
                    text: context.tr('Lösung: {0}', [
                      question.solutionLabel.isEmpty
                          ? '–'
                          : question.solutionLabel,
                    ]),
                  ),
                  if (question.adminNotes.trim().isNotEmpty) ...[
                    const SizedBox(height: QuizmoSpace.md),
                    _Fact(
                      icon: Icons.sticky_note_2_outlined,
                      text: context.tr('Notiz: {0}', [
                        markdownToPlain(question.adminNotes),
                      ]),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ] else if (next != null) ...[
          const SizedBox(height: QuizmoSpace.xl),
          Text(
            context.tr('Nächste Frage: {0}', [markdownToPlain(next.prompt)]),
            style: theme.textTheme.titleLarge,
          ),
        ],
        if (game.slides.isNotEmpty) ...[
          const SizedBox(height: QuizmoSpace.xl),
          Text(
            context.tr('Folien'),
            style: theme.textTheme.titleSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: QuizmoSpace.xs),
          for (final slide in game.slides)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.xs),
              child: Row(
                children: [
                  // The slide on screen: icon and weight, not colour alone.
                  Icon(
                    game.activeSlide?.id == slide.id
                        ? Icons.play_arrow
                        : Icons.crop_square,
                    size: 20,
                    color: game.activeSlide?.id == slide.id
                        ? scheme.primary
                        : scheme.outline,
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(
                    child: Text(
                      slide.title,
                      style: TextStyle(
                        fontWeight: game.activeSlide?.id == slide.id
                            ? FontWeight.w700
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
        if (notice case final text? when text.isNotEmpty) ...[
          const SizedBox(height: QuizmoSpace.xl),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline,
                size: 16,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: QuizmoSpace.sm),
              Expanded(
                child: Text(
                  context.tr(text),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// How much a button of the remote weighs.
enum _Weight {
  /// The next step of the game: one per phase, at the very bottom.
  primary,

  /// Helpers next to it (hint, media, hide slide).
  secondary,

  /// Verdict "right".
  right,

  /// Verdict "wrong".
  wrong,
}

/// The buttons of the current phase, at the bottom (thumb zone).
class _Controls extends StatelessWidget {
  const _Controls({
    required this.game,
    required this.rights,
    required this.grades,
    required this.onGrade,
    required this.onSend,
    required this.nextRequestId,
  });

  final GameState game;
  final CoHostRights rights;
  final Map<String, bool> grades;
  final void Function(String playerId, bool correct) onGrade;
  final void Function(CoHostCommand) onSend;
  final String Function() nextRequestId;

  Widget _button(
    BuildContext context,
    String key,
    IconData icon,
    String label,
    CoHostCommand? command, {
    _Weight weight = _Weight.secondary,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final colors = QuizmoColors.of(context);
    final onPressed = command == null ? null : () => onSend(command);
    final child = Text(context.tr(label), textAlign: TextAlign.center);
    final style = switch (weight) {
      _Weight.primary => null,
      _Weight.secondary => FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.sm),
      ),
      _Weight.right => FilledButton.styleFrom(
        backgroundColor: colors.success,
        foregroundColor: colors.onSuccess,
      ),
      _Weight.wrong => FilledButton.styleFrom(
        backgroundColor: scheme.error,
        foregroundColor: scheme.onError,
      ),
    };
    return Padding(
      padding: const EdgeInsets.all(QuizmoSpace.xs),
      child: SizedBox(
        height: 56,
        child: weight == _Weight.secondary
            ? FilledButton.tonalIcon(
                key: ValueKey('cohost-$key'),
                style: style,
                onPressed: onPressed,
                icon: Icon(icon),
                label: child,
              )
            : FilledButton.icon(
                key: ValueKey('cohost-$key'),
                style: style,
                onPressed: onPressed,
                icon: Icon(icon),
                label: child,
              ),
      ),
    );
  }

  /// "Right" or "wrong" for one answer: icon, fill and tooltip.
  Widget _verdict(
    BuildContext context,
    String playerId, {
    required bool right,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final colors = QuizmoColors.of(context);
    final selected = grades[playerId] == right;
    final fill = right ? colors.success : scheme.error;
    final ink = right ? colors.onSuccess : scheme.onError;
    return IconButton(
      tooltip: context.tr(right ? 'Richtig' : 'Falsch'),
      isSelected: selected,
      iconSize: 28,
      constraints: const BoxConstraints(minWidth: 52, minHeight: 52),
      // Colours set for every state: the selected verdict is a full fill
      // with its icon, the open one an outline.
      style: ButtonStyle(
        backgroundColor: WidgetStatePropertyAll(
          selected ? fill : Colors.transparent,
        ),
        foregroundColor: WidgetStatePropertyAll(
          selected ? ink : scheme.onSurfaceVariant,
        ),
        side: WidgetStatePropertyAll(
          BorderSide(color: selected ? fill : scheme.outline),
        ),
      ),
      onPressed: () => onGrade(playerId, right),
      icon: Icon(right ? Icons.check : Icons.close),
      selectedIcon: Icon(right ? Icons.check_circle : Icons.cancel),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final round = game.round;
    final question = round.question;
    final open = round.status == RoundStatus.acceptingAnswers;
    final between =
        round.status == RoundStatus.idle ||
        round.status == RoundStatus.revealed;
    final grading = round.status == RoundStatus.locked && round.manualGrading;
    final betting = game.poker?.betting ?? false;
    final judging = round.activePlayerId != null && open;
    final toGrade = [
      for (final answer in round.answers.values)
        if (round.answerVerdicts[answer.playerId] == null) answer,
    ];
    // Lists that can grow (answers to judge, point corrections) scroll above
    // the fixed buttons, so the next step never leaves the thumb.
    final lists = <Widget>[
      if (grading && question != null)
        for (final answer in toGrade)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: QuizmoSpace.xs,
              vertical: QuizmoSpace.xs,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text:
                              '${game.players[answer.playerId]?.name ?? answer.playerId}: ',
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                        TextSpan(
                          text: _answerText(answer),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
                const SizedBox(width: QuizmoSpace.sm),
                _verdict(context, answer.playerId, right: true),
                const SizedBox(width: QuizmoSpace.sm),
                _verdict(context, answer.playerId, right: false),
              ],
            ),
          ),
      if (rights == CoHostRights.corrections && game.participantIds.isNotEmpty)
        Theme(
          // No divider lines of the tile inside the panel.
          data: theme.copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.sm),
            leading: const Icon(Icons.exposure),
            title: Text(context.tr('Punkte korrigieren')),
            children: [
              for (final id in game.participantIds)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: QuizmoSpace.sm,
                    vertical: 2,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          game.participantName(id) ?? id,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      for (final delta in const [-5, -1, 1, 5])
                        Padding(
                          padding: const EdgeInsets.only(left: QuizmoSpace.xs),
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 44),
                              padding: EdgeInsets.zero,
                              side: BorderSide(color: scheme.outlineVariant),
                            ),
                            onPressed: () => onSend(
                              PointsCommand(
                                participantId: id,
                                delta: delta,
                                requestId: nextRequestId(),
                              ),
                            ),
                            child: Text(
                              delta > 0 ? '+$delta' : '$delta',
                              style: const TextStyle(
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: QuizmoSpace.sm),
            ],
          ),
        ),
    ];
    return Material(
      color: scheme.surfaceContainerLow,
      shape: Border(top: BorderSide(color: scheme.outlineVariant)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.62,
        ),
        child: Padding(
          padding: const EdgeInsets.all(QuizmoSpace.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (lists.isNotEmpty)
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: lists,
                    ),
                  ),
                ),
              if (question != null && !between)
                Row(
                  children: [
                    Expanded(
                      child: _button(
                        context,
                        'hint',
                        Icons.lightbulb_outline,
                        'Tipp zeigen',
                        round.nextHint == null ? null : const HintCommand(),
                      ),
                    ),
                    Expanded(
                      child: _button(
                        context,
                        'media-pause',
                        Icons.pause,
                        'Medien Pause',
                        const MediaCommand(TvMediaAction.pause),
                      ),
                    ),
                    Expanded(
                      child: _button(
                        context,
                        'media-play',
                        Icons.play_arrow,
                        'Abspielen',
                        const MediaCommand(TvMediaAction.play),
                      ),
                    ),
                  ],
                ),
              if (betting)
                _button(
                  context,
                  'close-betting',
                  Icons.casino_outlined,
                  'Einsätze schließen',
                  const CloseBettingCommand(),
                  weight: _Weight.primary,
                )
              else if (open)
                _button(
                  context,
                  'end',
                  Icons.stop_circle_outlined,
                  'Antworten schließen',
                  const EndRoundCommand(),
                  // With somebody at the buzzer the verdict is the next step.
                  weight: judging ? _Weight.secondary : _Weight.primary,
                )
              else if (round.status == RoundStatus.locked && !grading)
                _button(
                  context,
                  'reveal',
                  Icons.visibility,
                  'Lösung zeigen',
                  const RevealCommand(),
                  weight: _Weight.primary,
                )
              else if (between) ...[
                if (game.activeSlide != null && game.showsSlide)
                  _button(
                    context,
                    'hide-slide',
                    Icons.slideshow,
                    'Folie ausblenden',
                    const SlideCommand(null),
                  ),
                _button(
                  context,
                  'next',
                  Icons.skip_next,
                  game.jeopardy != null
                      ? 'Feld am Host wählen'
                      : 'Nächste Frage',
                  game.jeopardy == null && game.nextPendingQuestion != null
                      ? const NextCommand()
                      : null,
                  weight: _Weight.primary,
                ),
              ],
              if (judging)
                Row(
                  children: [
                    Expanded(
                      child: _button(
                        context,
                        'buzzer-right',
                        Icons.check,
                        'Richtig',
                        const BuzzerJudgeCommand(correct: true),
                        weight: _Weight.right,
                      ),
                    ),
                    Expanded(
                      child: _button(
                        context,
                        'buzzer-wrong',
                        Icons.close,
                        'Falsch',
                        const BuzzerJudgeCommand(correct: false),
                        weight: _Weight.wrong,
                      ),
                    ),
                  ],
                ),
              if (grading && question != null)
                _button(
                  context,
                  'grades',
                  Icons.fact_check,
                  'Bewertung abschließen',
                  toGrade.every((answer) => grades.containsKey(answer.playerId))
                      ? GradesCommand(Map.of(grades))
                      : null,
                  weight: _Weight.primary,
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _answerText(AnswerSubmission answer) => switch (answer) {
    ShortAnswer(:final text) => text,
    _ => '…',
  };
}
