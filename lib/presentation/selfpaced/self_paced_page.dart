/// Self-paced play (#113): a player opens the invitation link, enters a name
/// and answers the questions one by one against the clock; after the
/// deadline the leaderboard and the solutions open. Loaded deferred.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../../core/net/self_paced_client.dart';
import '../common/question_media_view.dart';
import '../common/quiz_markdown.dart';
import '../l10n/app_localizations.dart';
import '../player/questions/multiple_choice_question_view.dart';
import '../player/questions/new_question_views.dart';
import 'self_paced_results_view.dart';
import 'self_paced_store.dart';

class SelfPacedPage extends StatefulWidget {
  const SelfPacedPage({
    required this.launchUri,
    this.client,
    this.store,
    super.key,
  });

  final Uri launchUri;
  final SelfPacedClient? client;
  final SelfPacedStore? store;

  @override
  State<SelfPacedPage> createState() => _SelfPacedPageState();
}

enum _Phase { loading, start, playing, done, results, error }

class _SelfPacedPageState extends State<SelfPacedPage> {
  late final SelfPacedClient _client =
      widget.client ?? SelfPacedClient(origin: widget.launchUri);
  late final SelfPacedStore _store = widget.store ?? SelfPacedStore();
  late final String _run = selfPacedRunOf(widget.launchUri) ?? '';
  final _name = TextEditingController();

  _Phase _phase = _Phase.loading;
  SelfPacedInfo? _info;
  SelfPacedTurn? _turn;
  SelfPacedResults? _results;
  ({String participantId, String token})? _me;
  String? _error;
  bool _busy = false;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _name.dispose();
    if (widget.client == null) _client.close();
    super.dispose();
  }

  String _describe(Object error) => switch (error) {
    SelfPacedException(code: 'unknown') => context.tr(
      'Dieses Quiz gibt es nicht (mehr).',
    ),
    SelfPacedException(code: 'over') => context.tr(
      'Die Teilnahme ist beendet.',
    ),
    SelfPacedException(code: 'name') => context.tr(
      'Bitte gib einen gültigen Namen ein.',
    ),
    SelfPacedException(code: 'taken') => context.tr(
      'Dieser Name ist schon vergeben.',
    ),
    SelfPacedException(code: 'full') => context.tr(
      'Es nehmen schon zu viele Personen teil.',
    ),
    SelfPacedException(code: 'early') => context.tr(
      'Die Ergebnisse gibt es erst nach dem Ende.',
    ),
    _ => context.tr('Der Server ist nicht erreichbar: {0}', ['$error']),
  };

  Future<void> _load() async {
    try {
      final info = await _client.info(_run);
      _info = info;
      if (info.over) {
        await _loadResults();
        return;
      }
      _me = await _store.participation(_run);
      if (_me != null) {
        await _next();
        return;
      }
      if (mounted) setState(() => _phase = _Phase.start);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.error;
        _error = _describe(error);
      });
    }
  }

  Future<void> _loadResults() async {
    final results = await _client.results(_run);
    if (!mounted) return;
    setState(() {
      _results = results;
      _phase = _Phase.results;
    });
  }

  Future<void> _join() async {
    if (_busy || _name.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final me = await _client.join(
        _run,
        name: _name.text.trim(),
        device: await _store.deviceKey(),
      );
      await _store.saveParticipation(_run, me.participantId, me.token);
      _me = me;
      await _next();
    } on Object catch (error) {
      if (mounted) setState(() => _error = _describe(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _next() async {
    final me = _me!;
    try {
      final turn = await _client.current(
        _run,
        participantId: me.participantId,
        token: me.token,
      );
      if (!mounted) return;
      _ticker?.cancel();
      if (turn is SelfPacedTurnQuestion) {
        _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
          if (!mounted) return;
          setState(() {});
          if (!DateTime.now().isBefore(turn.endsAtLocal)) {
            _ticker?.cancel();
            // Time is up: the server records the miss and moves on.
            unawaited(
              Future<void>.delayed(const Duration(seconds: 1), _afterTimeout),
            );
          }
        });
      }
      setState(() {
        _turn = turn;
        _error = null;
        _phase = turn is SelfPacedTurnDone ? _Phase.done : _Phase.playing;
      });
    } on SelfPacedException catch (error) {
      if (error.code == 'auth') {
        // The participation is gone (other server, removed run).
        _me = null;
        if (mounted) setState(() => _phase = _Phase.start);
        return;
      }
      if (mounted) setState(() => _error = _describe(error));
    } on Object catch (error) {
      if (mounted) setState(() => _error = _describe(error));
    }
  }

  Future<void> _afterTimeout() async {
    final turn = _turn;
    if (!mounted || turn is! SelfPacedTurnQuestion) return;
    // The grace of the server has to pass first.
    await Future<void>.delayed(const Duration(seconds: 3));
    if (mounted && identical(_turn, turn)) await _next();
  }

  Future<void> _submit(AnswerSubmission Function(int timestamp) build) async {
    final me = _me;
    if (_busy || me == null) return;
    setState(() => _busy = true);
    try {
      await _client.answer(
        _run,
        participantId: me.participantId,
        token: me.token,
        answer: build(DateTime.now().microsecondsSinceEpoch),
      );
      await _next();
    } on SelfPacedException catch (error) {
      // `done` or `invalid` after a timeout: simply move on.
      if (error.code == 'over') {
        if (mounted) setState(() => _error = _describe(error));
      } else {
        await _next();
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = _describe(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_info?.title ?? _results?.title ?? 'Quizmo')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: switch (_phase) {
            _Phase.loading => const Center(child: CircularProgressIndicator()),
            _Phase.error => _Message(
              icon: Icons.error_outline,
              text: _error ?? '',
              action: TextButton(
                onPressed: () {
                  setState(() => _phase = _Phase.loading);
                  unawaited(_load());
                },
                child: Text(context.tr('Erneut versuchen')),
              ),
            ),
            _Phase.start => _startView(context),
            _Phase.playing => _questionView(context),
            _Phase.done => _doneView(context),
            _Phase.results => SelfPacedResultsView(results: _results!),
          },
        ),
      ),
    ),
  );

  String _deadlineText(BuildContext context, DateTime deadline) {
    final local = deadline.toLocal();
    final localizations = MaterialLocalizations.of(context);
    return '${localizations.formatFullDate(local)}, '
        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
  }

  Widget _startView(BuildContext context) {
    final info = _info!;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(info.title, style: theme.textTheme.headlineMedium),
        if (info.description.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(info.description),
        ],
        const SizedBox(height: 16),
        Text(
          context.tr(
            '{0} Fragen, jede mit eigener Zeit. Du spielst allein und kannst nicht zurück. Teilnahme bis {1}; danach siehst du Rangliste und Lösungen über diesen Link.',
            ['${info.questions}', _deadlineText(context, info.deadline)],
          ),
        ),
        const SizedBox(height: 24),
        TextField(
          controller: _name,
          maxLength: 40,
          autofocus: true,
          decoration: InputDecoration(
            labelText: context.tr('Dein Name'),
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (_) => unawaited(_join()),
        ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              error,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        FilledButton.icon(
          onPressed: _busy ? null : () => unawaited(_join()),
          icon: const Icon(Icons.play_arrow),
          label: Text(context.tr('Los geht’s')),
        ),
      ],
    );
  }

  Widget _doneView(BuildContext context) {
    final points = (_turn as SelfPacedTurnDone?)?.points ?? 0;
    return _Message(
      icon: Icons.flag_outlined,
      text: context.tr(
        'Geschafft! Du hast {0} Punkte. Rangliste und Lösungen gibt es ab {1} über diesen Link.',
        ['$points', _deadlineText(context, _info!.deadline)],
      ),
      action: TextButton(
        onPressed: () => unawaited(
          _loadResults().catchError((Object error) {
            if (mounted) setState(() => _error = _describe(error));
          }),
        ),
        child: Text(context.tr('Ergebnisse ansehen')),
      ),
      error: _error,
    );
  }

  Widget _questionView(BuildContext context) {
    final turn = _turn! as SelfPacedTurnQuestion;
    final question = turn.question;
    final theme = Theme.of(context);
    final left = turn.endsAtLocal.difference(DateTime.now());
    final timeUp = left.isNegative || left == Duration.zero;
    final enabled = !_busy && !timeUp;
    final me = _me!;
    final baseUri = _client.mediaBase(
      _run,
      participantId: me.participantId,
      token: me.token,
    );
    final key = ValueKey('${question.id}-${turn.number}');
    AnswerSubmission Function(int) answer(
      AnswerSubmission Function(String, int) build,
    ) =>
        (timestamp) => build(me.participantId, timestamp);
    void send(AnswerSubmission Function(String id, int timestamp) build) =>
        unawaited(_submit(answer(build)));

    final Widget input = switch (question) {
      MultipleChoiceQuestion() => MultipleChoiceQuestionView(
        key: key,
        question: question,
        status: RoundStatus.acceptingAnswers,
        selectedOptionId: null,
        enabled: enabled,
        onSelect: (optionId) => send(
          (id, t) => MultipleChoiceAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: t,
            clockOffsetMicros: 0,
            optionId: optionId,
          ),
        ),
        onSubmitMultiple: (optionIds) => send(
          (id, t) => MultipleChoiceAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: t,
            clockOffsetMicros: 0,
            optionIds: List.unmodifiable(optionIds),
          ),
        ),
      ),
      ShortAnswerQuestion() => ShortAnswerQuestionView(
        key: key,
        question: question,
        enabled: enabled,
        onSubmit: (text) => send(
          (id, t) => ShortAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: t,
            clockOffsetMicros: 0,
            text: text,
          ),
        ),
      ),
      OrderingQuestion() => OrderingQuestionView(
        key: key,
        question: question,
        enabled: enabled,
        onSubmit: (itemIds) => send(
          (id, t) => OrderingAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: t,
            clockOffsetMicros: 0,
            itemIds: itemIds,
          ),
        ),
      ),
      MatchingQuestion() => MatchingQuestionView(
        key: key,
        question: question,
        enabled: enabled,
        onSubmit: (pairs) => send(
          (id, t) => MatchingAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: t,
            clockOffsetMicros: 0,
            pairs: pairs,
          ),
        ),
      ),
      EstimationQuestion() => EstimationQuestionView(
        key: key,
        question: question,
        enabled: enabled,
        onSubmit: (value) => send(
          (id, t) => EstimationAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: t,
            clockOffsetMicros: 0,
            value: value,
          ),
        ),
      ),
      TrueFalseQuestion() => TrueFalseQuestionView(
        key: key,
        question: question,
        enabled: enabled,
        onSubmit: (value) => send(
          (id, t) => TrueFalseAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: t,
            clockOffsetMicros: 0,
            value: value,
          ),
        ),
      ),
      LocationQuestion() => LocationQuestionView(
        key: key,
        question: question,
        enabled: enabled,
        onSubmit: (point) => send(
          (id, t) => LocationAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: t,
            clockOffsetMicros: 0,
            latitude: point.latitude,
            longitude: point.longitude,
          ),
        ),
      ),
      ImagePinQuestion() => ImagePinQuestionView(
        key: key,
        question: question,
        baseUri: baseUri,
        enabled: enabled,
        onSubmit: (x, y) => send(
          (id, t) => ImagePinAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: t,
            clockOffsetMicros: 0,
            x: x,
            y: y,
          ),
        ),
      ),
      // Never served: they need a host (buzzer, judging).
      BuzzerQuestion() || CreativeQuestion() => const SizedBox.shrink(),
    };

    final seconds = left.isNegative ? 0 : (left.inMilliseconds / 1000).ceil();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                context.tr('Frage {0} von {1}', [
                  '${turn.number}',
                  '${turn.count}',
                ]),
                style: theme.textTheme.titleMedium,
              ),
            ),
            Icon(
              Icons.timer_outlined,
              color: seconds <= 5 ? theme.colorScheme.error : null,
            ),
            const SizedBox(width: 4),
            Text(
              timeUp
                  ? context.tr('Zeit abgelaufen')
                  : seconds >= 120
                  ? '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}'
                  : '$seconds s',
              style: theme.textTheme.titleMedium?.copyWith(
                color: seconds <= 5 ? theme.colorScheme.error : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(value: (turn.number - 1) / turn.count),
        const SizedBox(height: 16),
        if (question is! MultipleChoiceQuestion) ...[
          QuizMarkdown(question.prompt, style: theme.textTheme.headlineSmall),
          const SizedBox(height: 16),
        ],
        QuestionMediaView(media: question.stageMedia, baseUri: baseUri),
        const SizedBox(height: 16),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              error,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        input,
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.text,
    this.action,
    this.error,
  });

  final IconData icon;
  final String text;
  final Widget? action;
  final String? error;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 48),
        const SizedBox(height: 16),
        Text(
          text,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (error case final error?) ...[
          const SizedBox(height: 8),
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        ?action,
      ],
    ),
  );
}
