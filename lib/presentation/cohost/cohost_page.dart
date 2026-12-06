/// The remote control of a co-host (#98): a phone that runs the game while the
/// quizmaster walks around. Big buttons in the thumb zone; the moderation
/// card shows question, solution and notes of the host.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../backend/server_launcher.dart' show defaultServerPort;
import '../../core/engine/co_host.dart';
import '../../core/engine/quiz_engine_event.dart' show TvMediaAction;
import '../../core/models/models.dart';
import '../../core/net/quiz_client.dart';
import '../../core/net/session_uri.dart';
import '../l10n/app_localizations.dart';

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
      if (mounted) {
        setState(() {
          _connecting = false;
          _error = '$error';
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
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Co-Host'))),
      body: SafeArea(
        child: game == null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_connecting) const CircularProgressIndicator(),
                      if (_error case final error?) ...[
                        Text(error, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _connect,
                          child: Text(context.tr('Erneut verbinden')),
                        ),
                      ],
                    ],
                  ),
                ),
              )
            : Column(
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
    final round = game.round;
    final question = round.question;
    final next = game.nextPendingQuestion;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(switch (round.status) {
          RoundStatus.idle => context.tr('Zwischen den Fragen'),
          RoundStatus.acceptingAnswers => context.tr('Antworten offen'),
          RoundStatus.locked => context.tr('Antworten geschlossen'),
          RoundStatus.revealed => context.tr('Lösung gezeigt'),
        }, style: theme.textTheme.labelLarge),
        if (question != null) ...[
          const SizedBox(height: 8),
          Text(
            markdownToPlain(question.prompt),
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            context.tr('Lösung: {0}', [
              question.solutionLabel.isEmpty ? '–' : question.solutionLabel,
            ]),
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          if (question.adminNotes.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              context.tr('Notiz: {0}', [markdownToPlain(question.adminNotes)]),
            ),
          ],
          if (round.activePlayerId case final id?)
            Text(
              context.tr('Am Buzzer: {0}', [game.players[id]?.name ?? id]),
              style: theme.textTheme.titleMedium,
            ),
          Text(context.tr('{0} Antworten', [round.answers.length])),
        ] else if (next != null)
          Text(
            context.tr('Nächste Frage: {0}', [markdownToPlain(next.prompt)]),
            style: theme.textTheme.titleMedium,
          ),
        if (game.slides.isNotEmpty) ...[
          const Divider(),
          Text(context.tr('Folien'), style: theme.textTheme.labelLarge),
          for (final slide in game.slides)
            Text(
              '${game.activeSlide?.id == slide.id ? '▶ ' : ''}${slide.title}',
            ),
        ],
        if (notice case final text? when text.isNotEmpty) ...[
          const Divider(),
          Text(context.tr(text), style: theme.textTheme.bodySmall),
        ],
      ],
    );
  }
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
    CoHostCommand? command,
  ) => Padding(
    padding: const EdgeInsets.all(4),
    child: SizedBox(
      height: 56,
      child: FilledButton.tonalIcon(
        key: ValueKey('cohost-$key'),
        onPressed: command == null ? null : () => onSend(command),
        icon: Icon(icon),
        label: Text(context.tr(label)),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final round = game.round;
    final question = round.question;
    final open = round.status == RoundStatus.acceptingAnswers;
    final between =
        round.status == RoundStatus.idle ||
        round.status == RoundStatus.revealed;
    final grading = round.status == RoundStatus.locked && round.manualGrading;
    final betting = game.poker?.betting ?? false;
    final toGrade = [
      for (final answer in round.answers.values)
        if (round.answerVerdicts[answer.playerId] == null) answer,
    ];
    return Material(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (grading && question != null) ...[
              for (final answer in toGrade)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${game.players[answer.playerId]?.name ?? answer.playerId}: '
                        '${_answerText(answer)}',
                      ),
                    ),
                    IconButton(
                      tooltip: context.tr('Richtig'),
                      isSelected: grades[answer.playerId] == true,
                      onPressed: () => onGrade(answer.playerId, true),
                      icon: const Icon(Icons.check_circle_outline),
                      selectedIcon: const Icon(Icons.check_circle),
                    ),
                    IconButton(
                      tooltip: context.tr('Falsch'),
                      isSelected: grades[answer.playerId] == false,
                      onPressed: () => onGrade(answer.playerId, false),
                      icon: const Icon(Icons.cancel_outlined),
                      selectedIcon: const Icon(Icons.cancel),
                    ),
                  ],
                ),
              _button(
                context,
                'grades',
                Icons.fact_check,
                'Bewertung abschließen',
                toGrade.every((answer) => grades.containsKey(answer.playerId))
                    ? GradesCommand(Map.of(grades))
                    : null,
              ),
            ],
            if (round.activePlayerId != null && open)
              Row(
                children: [
                  Expanded(
                    child: _button(
                      context,
                      'buzzer-right',
                      Icons.check,
                      'Richtig',
                      const BuzzerJudgeCommand(correct: true),
                    ),
                  ),
                  Expanded(
                    child: _button(
                      context,
                      'buzzer-wrong',
                      Icons.close,
                      'Falsch',
                      const BuzzerJudgeCommand(correct: false),
                    ),
                  ),
                ],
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
              )
            else if (open)
              _button(
                context,
                'end',
                Icons.stop_circle_outlined,
                'Antworten schließen',
                const EndRoundCommand(),
              )
            else if (round.status == RoundStatus.locked && !grading)
              _button(
                context,
                'reveal',
                Icons.visibility,
                'Lösung zeigen',
                const RevealCommand(),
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
                game.jeopardy != null ? 'Feld am Host wählen' : 'Nächste Frage',
                game.jeopardy == null && game.nextPendingQuestion != null
                    ? const NextCommand()
                    : null,
              ),
            ],
            if (rights == CoHostRights.corrections &&
                game.participantIds.isNotEmpty)
              ExpansionTile(
                title: Text(context.tr('Punkte korrigieren')),
                children: [
                  for (final id in game.participantIds)
                    Row(
                      children: [
                        Expanded(child: Text(game.participantName(id) ?? id)),
                        for (final delta in const [-5, -1, 1, 5])
                          TextButton(
                            onPressed: () => onSend(
                              PointsCommand(
                                participantId: id,
                                delta: delta,
                                requestId: nextRequestId(),
                              ),
                            ),
                            child: Text(delta > 0 ? '+$delta' : '$delta'),
                          ),
                      ],
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  String _answerText(AnswerSubmission answer) => switch (answer) {
    ShortAnswer(:final text) => text,
    _ => '…',
  };
}
