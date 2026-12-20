/// Self-paced play (#113): a player opens the invitation link, enters a name
/// and answers the questions one by one against the clock; after the
/// deadline the leaderboard and the solutions open. Loaded deferred.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/net/self_paced_client.dart';
import '../common/question_media_view.dart';
import '../common/quiz_markdown.dart';
import '../common/quizmo_logo.dart';
import '../common/circus.dart';
import '../common/quizmo_theme.dart';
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

  /// The name this device joined with in this visit; marks the own entry in
  /// the results.
  String? _ownName;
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
      _ownName = _name.text.trim();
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
  Widget build(BuildContext context) {
    // Start, waiting and end stand in the stage light; questions and results
    // need the calm ground.
    final onStage = switch (_phase) {
      _Phase.loading || _Phase.error || _Phase.start || _Phase.done => true,
      _Phase.playing || _Phase.results => false,
    };
    final body = SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: onStage ? 520 : 760),
          child: switch (_phase) {
            _Phase.loading => const Center(child: CircularProgressIndicator()),
            _Phase.error => _Message(
              icon: Icons.cloud_off_outlined,
              tone: _MessageTone.error,
              text: _error ?? '',
              action: FilledButton.tonalIcon(
                onPressed: () {
                  setState(() => _phase = _Phase.loading);
                  unawaited(_load());
                },
                icon: const Icon(Icons.refresh),
                label: Text(context.tr('Erneut versuchen')),
              ),
            ),
            _Phase.start => _startView(context),
            _Phase.playing => _questionView(context),
            _Phase.done => _doneView(context),
            _Phase.results => SelfPacedResultsView(
              results: _results!,
              ownName: _ownName,
            ),
          },
        ),
      ),
    );
    return Scaffold(
      extendBodyBehindAppBar: onStage,
      appBar: AppBar(
        backgroundColor: onStage ? Colors.transparent : null,
        // The start view names the quiz itself, large.
        title: _phase == _Phase.start
            ? const QuizmoLogo(size: 32)
            : Text(_info?.title ?? _results?.title ?? 'Quizmo'),
      ),
      body: onStage ? QuizmoBackdrop(child: body) : body,
    );
  }

  String _deadlineText(BuildContext context, DateTime deadline) {
    final local = deadline.toLocal();
    final localizations = MaterialLocalizations.of(context);
    return '${localizations.formatFullDate(local)}, '
        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
  }

  Widget _startView(BuildContext context) {
    final info = _info!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(QuizmoSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The way in: awning, then the ticket with the title and, on its
          // stub, the deadline people look for again.
          const AwningBand(),
          const SizedBox(height: QuizmoSpace.md),
          TicketCard(
            // Room for a deadline on two lines, also with large text.
            stubExtent: 24 + MediaQuery.textScalerOf(context).scale(72),
            padding: const EdgeInsets.symmetric(
              horizontal: QuizmoSpace.lg,
              vertical: QuizmoSpace.md,
            ),
            stub: MergeSemantics(
              child: Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(QuizmoRadius.md),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(QuizmoSpace.sm),
                      child: Icon(
                        Icons.event_outlined,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: QuizmoSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.tr('Teilnahme bis'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          _deadlineText(context, info.deadline),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(info.title, style: theme.textTheme.displaySmall),
                if (info.description.isNotEmpty) ...[
                  const SizedBox(height: QuizmoSpace.md),
                  Text(
                    info.description,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: QuizmoSpace.lg),
          Text(
            context.tr(
              '{0} Fragen, jede mit eigener Zeit. Du spielst allein und kannst nicht zurück. Teilnahme bis {1}; danach siehst du Rangliste und Lösungen über diesen Link.',
              ['${info.questions}', _deadlineText(context, info.deadline)],
            ),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          const SizedBox(height: QuizmoSpace.xl),
          TextField(
            controller: _name,
            maxLength: 40,
            autofocus: true,
            textInputAction: TextInputAction.go,
            textCapitalization: TextCapitalization.words,
            style: theme.textTheme.titleMedium,
            decoration: InputDecoration(
              labelText: context.tr('Dein Name'),
              prefixIcon: const Icon(Icons.person_outline),
              isDense: false,
              // The reason stands at the field it belongs to.
              errorText: _error,
              errorMaxLines: 3,
            ),
            onSubmitted: (_) => unawaited(_join()),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          SizedBox(
            height: 56,
            child: FilledButton.icon(
              onPressed: _busy ? null : () => unawaited(_join()),
              icon: _busy
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow),
              label: Text(context.tr('Los geht’s')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _doneView(BuildContext context) {
    final points = (_turn as SelfPacedTurnDone?)?.points ?? 0;
    return _Message(
      icon: Icons.flag_outlined,
      tone: _MessageTone.accent,
      headline: context.tr('{0} Pkt.', ['$points']),
      text: context.tr(
        'Geschafft! Du hast {0} Punkte. Rangliste und Lösungen gibt es ab {1} über diesen Link.',
        ['$points', _deadlineText(context, _info!.deadline)],
      ),
      action: OutlinedButton.icon(
        onPressed: () => unawaited(
          _loadResults().catchError((Object error) {
            if (mounted) setState(() => _error = _describe(error));
          }),
        ),
        icon: const Icon(Icons.leaderboard_outlined),
        label: Text(context.tr('Ergebnisse ansehen')),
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
    final scheme = theme.colorScheme;
    // Amber while the time runs out, the error colour for the last seconds;
    // the number itself always says how much is left.
    final urgent = timeUp || seconds <= 5;
    final running = !urgent && seconds <= 10;
    final clockFill = urgent
        ? scheme.errorContainer
        : running
        ? scheme.tertiaryContainer
        : scheme.surfaceContainerHigh;
    final clockInk = urgent
        ? scheme.onErrorContainer
        : running
        ? scheme.onTertiaryContainer
        : scheme.onSurface;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(
        QuizmoSpace.lg,
        QuizmoSpace.sm,
        QuizmoSpace.lg,
        QuizmoSpace.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.tr('Frage {0} von {1}', [
                    '${turn.number}',
                    '${turn.count}',
                  ]),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: QuizmoSpace.md),
              AnimatedContainer(
                duration: QuizmoMotion.of(context, QuizmoMotion.base),
                padding: const EdgeInsets.symmetric(
                  horizontal: QuizmoSpace.md,
                  vertical: QuizmoSpace.sm,
                ),
                decoration: BoxDecoration(
                  color: clockFill,
                  borderRadius: BorderRadius.circular(QuizmoRadius.pill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      timeUp ? Icons.timer_off_outlined : Icons.timer_outlined,
                      size: 20,
                      color: clockInk,
                    ),
                    const SizedBox(width: QuizmoSpace.xs),
                    Text(
                      timeUp
                          ? context.tr('Zeit abgelaufen')
                          : seconds >= 120
                          ? '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}'
                          : '$seconds s',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: clockInk,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QuizmoSpace.md),
          ClipRRect(
            borderRadius: BorderRadius.circular(QuizmoRadius.pill),
            child: LinearProgressIndicator(
              value: (turn.number - 1) / turn.count,
              minHeight: 6,
            ),
          ),
        ],
      ),
    );
    // Progress and clock stay in view while a long question scrolls.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        const Divider(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(QuizmoSpace.lg),
            children: [
              if (question is! MultipleChoiceQuestion) ...[
                QuizMarkdown(
                  question.prompt,
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: QuizmoSpace.lg),
              ],
              QuestionMediaView(media: question.stageMedia, baseUri: baseUri),
              const SizedBox(height: QuizmoSpace.lg),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(bottom: QuizmoSpace.md),
                  child: _ErrorLine(error),
                ),
              input,
            ],
          ),
        ),
      ],
    );
  }
}

/// What went wrong, with an icon so colour is not the only signal.
class _ErrorLine extends StatelessWidget {
  const _ErrorLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, size: 20, color: scheme.error),
          const SizedBox(width: QuizmoSpace.sm),
          Expanded(
            child: Text(text, style: TextStyle(color: scheme.error)),
          ),
        ],
      ),
    );
  }
}

enum _MessageTone { neutral, accent, error }

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.text,
    this.tone = _MessageTone.neutral,
    this.headline,
    this.action,
    this.error,
  });

  final IconData icon;
  final String text;
  final _MessageTone tone;

  /// The one thing to see first (the points), above [text].
  final String? headline;
  final Widget? action;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (fill, ink) = switch (tone) {
      _MessageTone.neutral => (
        scheme.surfaceContainerHigh,
        scheme.onSurfaceVariant,
      ),
      _MessageTone.accent => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      _MessageTone.error => (scheme.errorContainer, scheme.onErrorContainer),
    };
    return SingleChildScrollView(
      padding: const EdgeInsets.all(QuizmoSpace.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
            child: Padding(
              padding: const EdgeInsets.all(QuizmoSpace.lg),
              child: Icon(icon, size: 40, color: ink),
            ),
          ),
          const SizedBox(height: QuizmoSpace.xl),
          if (headline case final headline?) ...[
            Text(
              headline,
              textAlign: TextAlign.center,
              style: theme.textTheme.displayMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: QuizmoSpace.md),
          ],
          Text(
            text,
            textAlign: TextAlign.center,
            style: headline == null
                ? theme.textTheme.titleMedium
                : theme.textTheme.bodyLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
          ),
          if (error case final error?) ...[
            const SizedBox(height: QuizmoSpace.lg),
            _ErrorLine(error),
          ],
          if (action case final action?) ...[
            const SizedBox(height: QuizmoSpace.xl),
            action,
          ],
        ],
      ),
    );
  }
}
