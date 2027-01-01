import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/models.dart';
import '../engine/session_access.dart';

final class RecoveryException implements Exception {
  const RecoveryException(this.message);
  final String message;
  @override
  String toString() => message;
}

final class RecoveryRecord {
  const RecoveryRecord(this.checkpoint, this.quiz);
  final String checkpoint;
  final String quiz;
  SessionCheckpoint decode() =>
      SessionCheckpoint.decode(checkpoint, quizDocument: quiz);
  bool matches(RecoveryRecord? other) =>
      other != null && checkpoint == other.checkpoint && quiz == other.quiz;
}

final class SessionCheckpoint {
  SessionCheckpoint({
    required this.sessionId,
    required this.quiz,
    required this.game,
    required this.savedAtMicros,
    required this.resumeTokenHashes,
    this.previousJoinUri,
    this.accessState = const SessionAccessState(),
  });

  static const schemaVersion = 4;
  final SessionAccessState accessState;
  final String sessionId;
  final Quiz quiz;
  final GameState game;
  final int savedAtMicros;
  final Map<String, String> resumeTokenHashes;
  final Uri? previousJoinUri;

  String encode({String? quizDocument, String? quizDigest}) {
    final document = quizDocument ?? jsonEncode(quiz.toJson());
    final rest = game.copyWith(
      questionBank: const [],
      round: RoundState.idle,
      roundHistory: const [],
      reportRounds: const [],
      corrections: const [],
    );
    final payload = _PayloadWriter()
      ..field('sessionId', sessionId, first: true)
      ..field(
        'quizSha256',
        quizDigest ?? sha256.convert(utf8.encode(document)).toString(),
      )
      ..text(',"game":{');
    const own = {
      'questionBank',
      'round',
      'roundHistory',
      'reportRounds',
      'corrections',
    };
    payload.field('round', game.round.toReferenceJson(), first: true);
    for (final MapEntry(:key, :value) in rest.toJson().entries) {
      if (!own.contains(key)) payload.field(key, value);
    }
    payload
      ..finished(
        'roundHistory',
        game.roundHistory,
        (round) => round.toReferenceJson(archived: true),
      )
      ..finished(
        'reportRounds',
        game.reportRounds,
        (entry) => entry.toJson(asReference: true),
      )
      ..finished(
        'corrections',
        game.corrections,
        (entry) => entry.toJson(asReference: true),
      )
      ..text('}')
      ..field('savedAtMicros', savedAtMicros)
      ..field('resumeTokenHashes', resumeTokenHashes)
      ..field('previousJoinUri', previousJoinUri?.toString())
      ..field('access', accessState.toJson())
      ..text('}');
    return payload.envelope(schemaVersion);
  }

  static SessionCheckpoint decode(
    String contents, {
    required String quizDocument,
  }) {
    try {
      final decoded = jsonDecode(contents);
      if (decoded is! JsonMap) {
        throw const RecoveryException('Recovery file must be a JSON object.');
      }
      final version = decoded['schemaVersion'];
      if (version is! num || !version.isFinite || version != version.toInt()) {
        throw const RecoveryException(
          'Recovery schemaVersion must be an integer.',
        );
      }
      if (version > schemaVersion) {
        throw const RecoveryException(
          'This recovery file needs a newer Quizmo. Update Quizmo and retry.',
        );
      }
      return switch (version.toInt()) {
        1 => _decodeV1(decoded, quizDocument),
        2 => _decodeSnapshot(decoded, quizDocument),
        3 => _decodeSnapshot(decoded, quizDocument),
        4 => _decodeSnapshot(decoded, quizDocument),
        _ => throw const RecoveryException(
          'Unsupported recovery schemaVersion.',
        ),
      };
    } on RecoveryException {
      rethrow;
    } on QuizSchemaUpdateRequiredException {
      throw const RecoveryException(
        'This recovery file needs a newer Quizmo. Update Quizmo and retry.',
      );
    } on FormatException {
      throw const RecoveryException('Recovery file contains invalid JSON.');
    } on JsonContractException catch (error) {
      throw RecoveryException('Incomplete recovery file: ${error.message}');
    } on QuizValidationException catch (error) {
      throw RecoveryException(
        'Invalid recovery quiz: ${error.messages.join(' ')}',
      );
    }
  }

  static SessionCheckpoint _decodeV1(JsonMap envelope, String quizDocument) =>
      _decodeSnapshot(envelope, quizDocument, legacy: true);

  static SessionCheckpoint _decodeSnapshot(
    JsonMap envelope,
    String quizDocument, {
    bool legacy = false,
  }) {
    if (envelope.length != 3) {
      throw const RecoveryException('Incomplete or unknown recovery fields.');
    }
    final payload = envelope.readString('payload');
    if (sha256.convert(utf8.encode(payload)).toString() !=
        envelope.readString('sha256')) {
      throw const RecoveryException(
        'Recovery checksum failed. The saved game was not changed.',
      );
    }
    final decoded = jsonDecode(payload);
    if (decoded is! JsonMap) {
      throw const RecoveryException('Recovery payload must be a JSON object.');
    }
    if (sha256.convert(utf8.encode(quizDocument)).toString() !=
        decoded.readString('quizSha256')) {
      throw const RecoveryException(
        'Recovery quiz or media is missing or damaged.',
      );
    }
    final quizJson = jsonDecode(quizDocument);
    if (quizJson is! JsonMap) {
      throw const RecoveryException('Invalid saved quiz.');
    }
    final quiz = Quiz.fromJson(quizJson);
    final questions = {for (final q in quiz.questions) q.id: q};
    JsonMap expandRound(JsonMap reference) {
      final id = reference.readStringOrNull('questionId');
      if (!reference.containsKey('questionId') ||
          reference.containsKey('question') ||
          id != null && !questions.containsKey(id)) {
        throw const RecoveryException('Invalid recovery question reference.');
      }
      return {
        ...Map.of(reference)..remove('questionId'),
        'question': questions[id]?.toJson(),
      };
    }

    final storedGame = decoded.readObject('game');
    // A game saved with a quiz before Markdown keeps its slides as plain text.
    if ((quizJson['schemaVersion'] as num?) case final version?
        when version < 15) {
      if (storedGame['slides'] case final List<Object?> slides) {
        storedGame['slides'] = [
          for (final slide in slides)
            slide is JsonMap ? escapeSlideText(slide) : slide,
        ];
      }
      if (storedGame['activeSlide'] case final JsonMap slide) {
        storedGame['activeSlide'] = escapeSlideText(slide);
      }
    }
    if (legacy) {
      if (storedGame.containsKey('corrections')) {
        throw const RecoveryException('Unknown legacy recovery fields.');
      }
      storedGame['corrections'] = <Object?>[];
    }
    if (storedGame.containsKey('questionBank')) {
      throw const RecoveryException(
        'Invalid recovery question bank reference.',
      );
    }
    final rawGame = {
      ...storedGame,
      'questionBank': quiz.questions.map((q) => q.toJson()).toList(),
      'round': expandRound(storedGame.readObject('round')),
      'roundHistory': storedGame.readList('roundHistory', expandRound),
      'reportRounds':
          envelope['schemaVersion'] != 4 && storedGame['reportRounds'] == null
          ? <Object?>[]
          : storedGame.readList(
              'reportRounds',
              (entry) => {
                ...entry,
                'round': expandRound(entry.readObject('round')),
              },
            ),
      'corrections': storedGame.readList(
        'corrections',
        (entry) => {
          ...entry,
          'beforeRound': switch (entry.readObjectOrNull('beforeRound')) {
            final round? => expandRound(round),
            null => null,
          },
          'afterRound': switch (entry.readObjectOrNull('afterRound')) {
            final round? => expandRound(round),
            null => null,
          },
        },
      ),
    };
    final game = GameState.fromJson(rawGame);
    _requireComplete(rawGame, game.toJson());
    final hashes = readStringMap(decoded, 'resumeTokenHashes');
    final checkpoint = SessionCheckpoint(
      sessionId: decoded.readString('sessionId'),
      quiz: quiz,
      game: game,
      savedAtMicros: decoded.readInt('savedAtMicros'),
      resumeTokenHashes: hashes,
      accessState:
          envelope['schemaVersion'] == 3 || envelope['schemaVersion'] == 4
          ? SessionAccessState.fromJson(decoded.readObject('access'))
          : const SessionAccessState(),
      previousJoinUri: switch (decoded.readStringOrNull('previousJoinUri')) {
        null => null,
        final value => Uri.parse(value),
      },
    );
    if (!decoded.containsKey('previousJoinUri') ||
        decoded.length !=
            (envelope['schemaVersion'] == 3 || envelope['schemaVersion'] == 4
                ? 7
                : 6) ||
        decoded['savedAtMicros'] != checkpoint.savedAtMicros) {
      throw const RecoveryException('Incomplete recovery metadata.');
    }
    checkpoint.validate();
    return checkpoint;
  }

  void validate() {
    void require(bool valid, String message) {
      if (!valid) throw RecoveryException('Invalid recovery state: $message');
    }

    require(
      RegExp(r'^[a-zA-Z0-9_-]{16,80}$').hasMatch(sessionId),
      'session identity.',
    );
    require(savedAtMicros > 0 && game.hostTimeMicros > 0, 'save timestamp.');
    require(
      game.questionBank.length == quiz.questions.length &&
          List.generate(
            quiz.questions.length,
            (index) => game.questionBank[index] == quiz.questions[index],
          ).every((v) => v),
      'question bank does not match the saved quiz.',
    );
    require(
      game.totalQuestionCount == quiz.questions.length,
      'question count.',
    );
    final questions = {for (final q in quiz.questions) q.id: q};
    require(
      game.completedQuestionIds.every(questions.containsKey),
      'completed questions.',
    );
    require(
      game.players.entries.every(
        (e) =>
            e.key == e.value.id &&
            (e.value.teamId == null || game.teams.containsKey(e.value.teamId)),
      ),
      'player or team assignment.',
    );
    require(
      game.teams.entries.every((e) => e.key == e.value.id),
      'team identity.',
    );
    require(
      game.playerOrder.toSet().length == game.playerOrder.length &&
          game.playerOrder.every(game.players.containsKey),
      'player order.',
    );
    require(
      resumeTokenHashes.keys.every(game.players.containsKey) &&
          resumeTokenHashes.values.every(
            (v) => RegExp(r'^[0-9a-f]{64}$').hasMatch(v),
          ),
      'participant credentials.',
    );
    require(
      game.players.keys.every(resumeTokenHashes.containsKey),
      'missing participant credentials.',
    );
    require(
      !accessState.bannedPlayerIds.any(game.players.containsKey),
      'banned participant in roster.',
    );
    for (final round in [
      game.round,
      ...game.roundHistory,
      ...game.reportRounds.map((entry) => entry.round),
    ]) {
      final archived = !identical(round, game.round);
      final q = round.question;
      require(
        (q == null && round.status == RoundStatus.idle) ||
            (q != null && questions[q.id] == q),
        'round question.',
      );
      require(
        round.startedAtHostMicros == null ||
            round.startedAtHostMicros! <= game.hostTimeMicros,
        'round clock.',
      );
      require(
        round.hintTimesMicros.length <= (q?.hints.length ?? 0) &&
            (archived ||
                round.hintTimesMicros.every((t) => t <= game.hostTimeMicros)),
        'shown hints.',
      );
      require(
        (round.timerRestartedAtHostMicros == null ||
                // A buzzer opens a moment after its time was set (#231).
                round.timerRestartedAtHostMicros! <=
                    game.hostTimeMicros +
                        const Duration(minutes: 1).inMicroseconds) &&
            round.acceptedElapsedMicros.values.every((v) => v >= 0),
        'timer or accepted answer elapsed time.',
      );
      require(
        round.answers.entries.every(
          (e) =>
              e.key == e.value.playerId &&
              (archived || game.players.containsKey(e.key)) &&
              e.value.questionId == q?.id &&
              ((q?.accepts(e.value) ?? false) ||
                  (round.adoptedPlayerIds.contains(e.key) &&
                      (q?.acceptsDraft(e.value) ?? false)) ||
                  (e.value is VerbalAnswer && round.verbal)),
        ),
        'accepted answers.',
      );
      require(
        round.replacedAnswers.every(
          (answer) =>
              (archived || game.players.containsKey(answer.playerId)) &&
              answer.questionId == q?.id &&
              (q?.accepts(answer) ?? false),
        ),
        'replaced answers.',
      );
      require(
        round.adoptedPlayerIds.every(round.answers.containsKey),
        'adopted answers.',
      );
      require(
        round.buzzerQueue.every(
              (p) =>
                  (archived || game.players.containsKey(p.playerId)) &&
                  p.questionId == q?.id,
            ) &&
            round.buzzerQueue.map((p) => p.playerId).toSet().length ==
                round.buzzerQueue.length,
        'buzzer queue.',
      );
      require(
        archived ||
            round.activePlayerId == null ||
            game.players.containsKey(round.activePlayerId),
        'active player.',
      );
      require(
        (archived ||
                round.lockedOutPlayerIds.every(game.players.containsKey)) &&
            round.answerVerdicts.keys.every(round.answers.containsKey),
        'verdicts.',
      );
    }
    for (final record in game.reportRounds) {
      require(
        record.round.question != null &&
            record.round.startedAtHostMicros != null &&
            record.players.entries.every((e) => e.key == e.value.id) &&
            record.eligiblePlayerIds.every(record.players.containsKey) &&
            record.disconnectedPlayerIds.every(record.players.containsKey) &&
            record.presses.entries.every(
              (e) =>
                  e.key == e.value.playerId &&
                  record.players.containsKey(e.key) &&
                  e.value.questionId == record.round.question?.id,
            ) &&
            record.chips.values.every((v) => v >= 0) &&
            record.wagers.values.every((v) => v >= 0),
        'report participation or chips.',
      );
    }
    require(
      game.scores.byPlayer.keys.every(game.players.containsKey) &&
          game.scores.history.every(
            (e) =>
                (e.isTeamBooking
                    ? e.playerId.isEmpty && game.teams.containsKey(e.teamId)
                    : game.players.containsKey(e.playerId)) &&
                (e.questionId.isEmpty ||
                    questions.containsKey(e.questionId) ||
                    // A Meme-Party books per round, not per question (#116).
                    (e.questionId == memeFinaleScoreId &&
                        game.meme?.finale?.tally != null) ||
                    switch ((game.meme, memeRoundOfScoreId(e.questionId))) {
                      (final meme?, final round?) => round <= meme.round,
                      _ => false,
                    }),
          ) &&
          game.scores.byTeam.keys.every(game.teams.containsKey),
      'score history.',
    );
    final totals = <String, int>{};
    final teamTotals = <String, int>{};
    for (final entry in game.scores.history) {
      if (entry.teamId case final teamId?) {
        teamTotals[teamId] = (teamTotals[teamId] ?? 0) + entry.points;
      } else {
        totals[entry.playerId] = (totals[entry.playerId] ?? 0) + entry.points;
      }
    }
    require(
      game.scores.byTeam.length == teamTotals.length &&
          game.scores.byTeam.entries.every((e) => e.value == teamTotals[e.key]),
      "team score totals do not match score history.",
    );
    require(
      game.players.keys.every(game.scores.byPlayer.containsKey) &&
          game.scores.byPlayer.entries.every(
            (e) => e.value == (totals[e.key] ?? 0),
          ),
      'score totals do not match score history.',
    );
    final corrections = <String, ManualCorrection>{};
    final reversed = <String>{};
    for (final entry in game.corrections) {
      require(
        entry.id.isNotEmpty &&
            !corrections.containsKey(entry.id) &&
            (entry.questionId == null
                ? entry.roundStartedAt == null &&
                      (entry.kind == CorrectionKind.points ||
                          entry.kind == CorrectionKind.chips)
                : questions.containsKey(entry.questionId) &&
                      (entry.roundStartedAt ?? 0) > 0) &&
            (entry.playerId.isNotEmpty ||
                (entry.teamId != null &&
                    (entry.kind == CorrectionKind.points ||
                        entry.kind == CorrectionKind.chips))) &&
            entry.atHostMicros > 0 &&
            entry.atHostMicros <= game.hostTimeMicros &&
            entry.participantName.isNotEmpty,
        'correction identity or timestamp.',
      );
      final before = entry.beforeValue;
      final after = entry.afterValue;
      final isReversal = entry.reversesId != null;
      final monetary =
          entry.kind == CorrectionKind.points ||
          entry.kind == CorrectionKind.chips;
      require(switch (entry.kind) {
        CorrectionKind.points =>
          before != null &&
              after != null &&
              after != before &&
              entry.chipDeltas.isEmpty &&
              (entry.targetsTeam
                  ? entry.scoreDeltas.isEmpty &&
                        entry.teamDeltas.length == 1 &&
                        entry.teamDeltas[entry.teamId] == after - before
                  : entry.teamDeltas.isEmpty &&
                        entry.scoreDeltas.length == 1 &&
                        entry.scoreDeltas[entry.playerId] == after - before),
        CorrectionKind.chips =>
          before != null &&
              after != null &&
              before >= 0 &&
              after >= 0 &&
              entry.teamId != null &&
              entry.chipDeltas.length == 1 &&
              entry.chipDeltas[entry.teamId] == after - before &&
              after != before &&
              entry.scoreDeltas.isEmpty &&
              entry.teamDeltas.isEmpty,
        CorrectionKind.answer =>
          (before == null || before == 0 || before == 1) &&
              (after == 0 || after == 1 || (isReversal && after == null)) &&
              before != after &&
              entry.scoreDeltas.isEmpty &&
              entry.chipDeltas.isEmpty,
        CorrectionKind.buzzer =>
          (before == null || before == 0 || before == 1) &&
              (after == 0 || after == 1 || (isReversal && after == null)) &&
              (isReversal ||
                  (entry.beforeRound?.activePlayerId == entry.playerId &&
                      entry.beforeRound?.status == RoundStatus.locked &&
                      (entry.afterRound?.buzzerVerdicts[entry.playerId] ==
                              after ||
                          // A miss that opened the steal round: the question
                          // started again, without the verdicts so far.
                          (after == 0 &&
                              entry.beforeJeopardy?.isStealRound == false &&
                              entry.afterJeopardy?.isStealRound == true &&
                              entry.afterRound!.buzzerVerdicts.isEmpty)))),
      }, 'correction values or effects.');
      require(
        entry.scoreDeltas.keys.every((id) => id.isNotEmpty) &&
            entry.chipDeltas.keys.every((id) => id.isNotEmpty) &&
            ((entry.kind == CorrectionKind.buzzer && !isReversal)
                ? entry.beforeRound != null && entry.afterRound != null
                : entry.beforeRound == null &&
                      entry.afterRound == null &&
                      entry.beforeJeopardy == null &&
                      entry.afterJeopardy == null &&
                      entry.beforePoker == null &&
                      entry.afterPoker == null &&
                      entry.beforeKnockout == null &&
                      entry.afterKnockout == null),
        'correction context.',
      );
      final original = corrections[entry.reversesId];
      require(
        entry.reversesId == null ||
            (original != null &&
                original.reversesId == null &&
                reversed.add(original.id) &&
                entry.kind == original.kind &&
                entry.playerId == original.playerId &&
                entry.teamId == original.teamId &&
                entry.questionId == original.questionId &&
                entry.roundStartedAt == original.roundStartedAt &&
                (monetary ||
                    (before == original.afterValue &&
                        after == original.beforeValue)) &&
                entry.scoreDeltas.length == original.scoreDeltas.length &&
                entry.chipDeltas.length == original.chipDeltas.length &&
                entry.scoreDeltas.entries.every(
                  (e) => e.value == -(original.scoreDeltas[e.key] ?? 0),
                ) &&
                entry.chipDeltas.entries.every(
                  (e) => e.value == -(original.chipDeltas[e.key] ?? 0),
                ) &&
                entry.teamDeltas.length == original.teamDeltas.length &&
                entry.teamDeltas.entries.every(
                  (e) => e.value == -(original.teamDeltas[e.key] ?? 0),
                )),
        'invalid counter-correction.',
      );
      require(
        (entry.beforeRound == null ||
                (entry.beforeRound!.question == questions[entry.questionId] &&
                    entry.beforeRound!.startedAtHostMicros ==
                        entry.roundStartedAt)) &&
            (entry.afterRound == null ||
                entry.afterRound!.question == questions[entry.questionId]),
        'correction round.',
      );
      corrections[entry.id] = entry;
    }
    require(
      game.wrongPenalty == quiz.format.wrongPenalty,
      'penalty for wrong answers.',
    );
    switch (quiz.format) {
      case StandardFormat(:final revealMode):
        require(
          game.jeopardy == null &&
              game.poker == null &&
              game.snowflake == null &&
              game.knockout == null &&
              game.revealMode == revealMode,
          'standard format.',
        );
      case KnockoutFormat(:final lives):
        final knockout = game.knockout;
        require(
          knockout != null &&
              knockout.startingLives == lives &&
              knockout.lives.values.every((v) => v >= 0) &&
              game.jeopardy == null &&
              game.poker == null &&
              game.snowflake == null,
          'knock-out configuration.',
        );
      case MemeFormat():
        require(
          game.jeopardy == null &&
              game.poker == null &&
              game.snowflake == null &&
              game.knockout == null &&
              game.meme != null &&
              game.mode is SoloMode,
          'Meme-Party.',
        );
      case SnowflakeFormat(:final scoring):
        require(
          game.snowflake == scoring &&
              game.jeopardy == null &&
              game.poker == null,
          'snowflake format.',
        );
      case JeopardyFormat(:final board):
        final j = game.jeopardy;
        require(
          j != null && j.board == board && game.poker == null,
          'Jeopardy board.',
        );
        if (j != null) {
          require(
            j.currentTeamId == null ||
                game.participantIds.contains(j.currentTeamId),
            'Jeopardy turn.',
          );
          require(
            [
              j.pendingDailyDoubleId,
              j.pendingPickQuestionId,
            ].whereType<String>().every(board.questionIds.contains),
            'pending Jeopardy cell.',
          );
        }
      case PokerFormat(:final startingChips, :final minStake, :final maxStake):
        final poker = game.poker;
        require(
          poker != null &&
              poker.startingChips == startingChips &&
              poker.minStake == minStake &&
              poker.maxStake == maxStake &&
              game.jeopardy == null &&
              game.mode is TeamMode,
          'poker configuration.',
        );
        if (poker != null) {
          require(
            poker.chips.keys.toSet().containsAll(game.teams.keys) &&
                poker.chips.keys.every(game.teams.containsKey) &&
                poker.chips.values.every((v) => v >= 0) &&
                poker.wagers.keys.every(game.teams.containsKey) &&
                poker.wagers.values.every((v) => v >= 0) &&
                poker.settledTeamIds.every(game.teams.containsKey),
            'poker balances.',
          );
        }
    }
    final jokers = game.jokers;
    require(
      quiz.jokers.isEmpty
          ? jokers == null
          : jokers != null &&
                jokers.jokers.length == quiz.jokers.length &&
                jokers.jokers.indexed.every(
                  (entry) => entry.$2 == quiz.jokers[entry.$1],
                ) &&
                jokers.used.keys.every(game.teams.containsKey) &&
                jokers.plays.every(
                  (play) => play.teamIds.every(game.teams.containsKey),
                ),
      'joker configuration.',
    );
    require(
      game.slides.length == quiz.slides.length &&
          game.slides.indexed.every(
            (entry) => entry.$2 == quiz.slides[entry.$1],
          ),
      'interstitial slides.',
    );
  }

  GameState pausedGame() => game.copyWith(
    recoveryPaused: true,
    tvMediaPaused: true,
    players: game.players.map(
      (id, player) => MapEntry(
        id,
        player.copyWith(
          isConnected: false,
          clockOffsetMicros: 0,
          roundTripMicros: 0,
          // Pictures live in memory only; the devices send theirs again.
          avatarId: null,
        ),
      ),
    ),
  );

  String exportReport() => const JsonEncoder.withIndent('  ').convert({
    'kind': 'quizmo-private-session-report',
    'schemaVersion': schemaVersion,
    'savedAtMicros': savedAtMicros,
    'quiz': quiz.toJson(),
    'game': game.toJson(),
  });
}

void _requireComplete(Object? actual, Object? canonical) {
  if (canonical is JsonMap) {
    if (actual is! JsonMap || actual.length != canonical.length) {
      throw const RecoveryException('Incomplete or unknown recovery fields.');
    }
    for (final key in canonical.keys) {
      if (!actual.containsKey(key)) {
        throw const RecoveryException('Incomplete recovery fields.');
      }
      _requireComplete(actual[key], canonical[key]);
    }
  } else if (canonical is List) {
    if (actual is! List || actual.length != canonical.length) {
      throw const RecoveryException('Incomplete recovery list.');
    }
    for (var i = 0; i < canonical.length; i++) {
      _requireComplete(actual[i], canonical[i]);
    }
  } else if (actual != canonical) {
    throw const RecoveryException('Invalid or lossy recovery value.');
  }
}

/// Writes the payload, its checksum and its place inside the envelope (a
/// JSON string in JSON) in one go. Rounds and corrections never change once
/// they are in the game: each is encoded once, and a later save only appends
/// it. Otherwise every save takes longer than the one before, and everything
/// the host sends waits for it (#258).
final class _PayloadWriter {
  _PayloadWriter() {
    _text.write('{');
  }

  /// Written, but not part of the checksum yet.
  final _text = StringBuffer();
  final _escaped = StringBuffer();
  late final Digest _digest;
  late final _checksum = sha256.startChunkedConversion(
    ChunkedConversionSink.withCallback((digests) => _digest = digests.single),
  );

  static final _finished = Expando<_Finished>('SessionCheckpoint.finished');

  void text(String json) => _text.write(json);

  void field(String key, Object? value, {bool first = false}) {
    if (!first) _text.write(',');
    _text
      ..write(jsonEncode(key))
      ..write(':')
      ..write(jsonEncode(value));
  }

  /// The list [key] of parts that stay as they are.
  void finished<T extends Object>(
    String key,
    List<T> parts,
    JsonMap Function(T part) toJson,
  ) {
    _text.write(',${jsonEncode(key)}:[');
    for (final (index, part) in parts.indexed) {
      if (index > 0) _text.write(',');
      _add(_Finished(_takeText()));
      _add(_finished[part] ??= _Finished(jsonEncode(toJson(part))));
    }
    _text.write(']');
  }

  String _takeText() {
    final text = '$_text';
    _text.clear();
    return text;
  }

  void _add(_Finished part) {
    _checksum.add(part.bytes);
    _escaped.write(part.escaped);
  }

  String envelope(int schemaVersion) {
    _add(_Finished(_takeText()));
    _checksum.close();
    return '{"schemaVersion":$schemaVersion,"sha256":"$_digest",'
        '"payload":"$_escaped"}';
  }
}

/// A piece of JSON as bytes for the checksum and escaped for the envelope.
final class _Finished {
  _Finished._(this.bytes, this.escaped);

  factory _Finished(String json) {
    final quoted = jsonEncode(json);
    return _Finished._(
      utf8.encode(json),
      quoted.substring(1, quoted.length - 1),
    );
  }

  final List<int> bytes;
  final String escaped;
}
