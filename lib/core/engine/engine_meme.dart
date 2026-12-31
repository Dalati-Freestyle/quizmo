part of 'quiz_engine_bloc.dart';

/// Meme-Party (#116): rounds of captioning random templates, a vote meme by
/// meme and points from the ratings. Pictures never travel through the
/// engine, only template ids, boxes and texts.
extension _MemeRules on QuizEngineBloc {
  /// The players of the round on stage the game waits for: disconnected
  /// ones too, until the host removes them (#225).
  Iterable<String> _memeWaitingFor(GameState game, MemeState meme) =>
      meme.assignments.keys.where(game.players.containsKey);

  /// [game] after a player was removed: a phase that only waited for them
  /// ends now, as if they had been done.
  GameState _memeAfterRemoval(GameState game) {
    final meme = game.meme;
    if (meme == null) return game;
    final waiting = _memeWaitingFor(game, meme);
    switch (meme.phase) {
      case MemePhase.writing when waiting.every(meme.entries.containsKey):
        return _closeMemeWriting(game, meme);
      case MemePhase.voting:
        final after = _memeAfterVote(game, meme);
        return identical(after, meme) ? game : _withMeme(game, after);
      case MemePhase.finaleShow || MemePhase.finaleVote:
        return _finaleAfterRemoval(game, meme);
      default:
        return game;
    }
  }

  GameState _withMeme(GameState game, MemeState meme) =>
      game.copyWith(meme: meme);

  int? _memeDeadline(MemeState meme, MemePhase phase) {
    final seconds = meme
        .copyWith(phase: phase, votesCompleteAtMicros: null)
        .phaseSeconds;
    return seconds == 0 ? null : _now() + seconds * 1000000;
  }

  /// The meme on stage was rated by everybody, or its time ran out: it
  /// stays for [memeVotePause] (with "Bewerten ohne Zeitlimit" until the
  /// host moves on), so the last ratings show and late ones still count.
  MemeState _memeVotesComplete(MemeState meme) {
    final now = _now();
    return meme.copyWith(
      votesCompleteAtMicros: now,
      deadlineMicros: meme.manualVoting
          ? null
          : now + memeVotePause.inMicroseconds,
    );
  }

  /// Everybody is done with the meme on stage: a short pause instead of the
  /// next meme right away, so the last rating shows on its phone (#136, #137).
  MemeState _memeAfterVote(GameState game, MemeState meme) =>
      !meme.votesComplete && memeVoteWaitsFor(game, meme).isEmpty
      ? _memeVotesComplete(meme)
      : meme;

  void _onStartMemeRound(
    StartMemeRoundEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    final meme = game.meme;
    if (meme == null ||
        game.recoveryPaused ||
        meme.phase == MemePhase.writing ||
        meme.phase == MemePhase.voting ||
        meme.phase == MemePhase.finaleShow ||
        meme.phase == MemePhase.finaleVote ||
        meme.phase == MemePhase.finished) {
      emit(state.copyWith(notice: 'Gerade kann keine Runde starten.'));
      return;
    }
    if (memeFinaleAhead(game) case final memes when memes.isNotEmpty) {
      emit(
        _publish(
          _startMemeFinale(game, meme, memes),
          notice: 'Das Finale beginnt.',
        ),
      );
      return;
    }
    // After its finale a party is over, even if rounds were added meanwhile.
    if (meme.round >= meme.rounds || meme.phase == MemePhase.finaleResult) {
      emit(
        _publish(
          _withMeme(
            game,
            meme.copyWith(phase: MemePhase.finished, deadlineMicros: null),
          ),
          notice: 'Die Meme-Party ist zu Ende.',
        ),
      );
      return;
    }
    final players = memeEligiblePlayers(game, meme);
    final pool = meme.templates.keys.toList();
    if (players.isEmpty || pool.isEmpty) {
      emit(
        state.copyWith(
          notice: pool.isEmpty
              ? 'Die Meme-Sets enthalten keine Vorlagen.'
              : 'Niemand ist bereit: Allen Geräten fehlen Meme-Sets.',
        ),
      );
      return;
    }
    final assignments = <String, String>{};
    final rerollQueue = <String, List<String>>{};
    final shown = {
      for (final entry in meme.shownCounts.entries) entry.key: {...entry.value},
    };
    for (final player in players) {
      // Streamed (#211): the template the device loaded ahead.
      final queued = _takeQueued(meme, player, assignments.values.toSet());
      final pick =
          queued.pick ??
          _drawMemeTemplate(
            meme,
            taken: assignments.values.toSet(),
            used: meme.usedCounts,
            shownToPlayer: shown[player] ?? const {},
            shownTotal: _memeShownTotal(shown),
          )!;
      if (queued.pick != null) rerollQueue[player] = queued.rest;
      assignments[player] = pick;
      final counts = shown.putIfAbsent(player, () => {});
      counts[pick] = (counts[pick] ?? 0) + 1;
    }
    _memeDrafts.clear();
    // With the shuffle on, every round after the first looks different from
    // the one before; the first keeps the style the host picked.
    final others = [
      for (final style in LookStyle.values)
        if (style != meme.style) style,
    ];
    final style = meme.shuffleStyle && meme.round > 0
        ? others[_memeRandom.nextInt(others.length)]
        : meme.style;
    emit(
      _publish(
        _withMeme(
          game.copyWith(isStarted: true),
          meme.copyWith(
            style: style,
            phase: MemePhase.writing,
            round: meme.round + 1,
            assignments: assignments,
            rerollsUsed: const {},
            upcoming: const {},
            rerollQueue: rerollQueue,
            entries: const {},
            votingOrder: const [],
            votingIndex: 0,
            votes: const {},
            buddies: const {},
            guesses: const {},
            results: const [],
            shownCounts: shown,
            deadlineMicros: _memeDeadline(meme, MemePhase.writing),
            votesCompleteAtMicros: null,
            phaseStartedAtMicros: _now(),
            extraTextsThisRound: null,
          ),
        ),
        notice: 'Meme-Runde ${meme.round + 1} gestartet.',
      ),
    );
  }

  /// Draws by the shares of the sets (#164), or from all templates alike.
  String? _drawMemeTemplate(
    MemeState meme, {
    required Set<String> taken,
    String? current,
    required Map<String, int> used,
    required Map<String, int> shownToPlayer,
    required Map<String, int> shownTotal,
  }) => switch (meme.weightedPools) {
    final groups? => pickWeightedMemeTemplate(
      groups: groups,
      random: _memeRandom,
      taken: taken,
      current: current,
      used: used,
      shownToPlayer: shownToPlayer,
      shownTotal: shownTotal,
    ),
    null => pickMemeTemplate(
      pool: meme.templates.keys.toList(),
      random: _memeRandom,
      taken: taken,
      current: current,
      used: used,
      shownToPlayer: shownToPlayer,
      shownTotal: shownTotal,
    ),
  };

  /// Shares of the sets for this session (#164), from the next draw on.
  void _onSetMemeWeights(
    SetMemeWeightsEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null) return;
    final weights = event.weights;
    final sizes = meme.setSizes;
    if (MemeFormat.weightErrors(meme.sets, weights).isNotEmpty ||
        (weights.isNotEmpty &&
            !weights.entries.any(
              (e) => e.value > 0 && (sizes[e.key] ?? 0) > 0,
            ))) {
      emit(state.copyWith(notice: 'Ungültige Anteile der Meme-Sets.'));
      return;
    }
    emit(
      _publish(
        _withMeme(
          state.game,
          meme.copyWith(weights: weights, upcoming: const {}),
        ),
        notice: 'Anteile der Meme-Sets geändert.',
      ),
    );
  }

  Map<String, int> _memeShownTotal(Map<String, Map<String, int>> shown) {
    final total = <String, int>{};
    for (final counts in shown.values) {
      for (final MapEntry(key: id, value: count) in counts.entries) {
        total[id] = (total[id] ?? 0) + count;
      }
    }
    return total;
  }

  void _onRerollMeme(RerollMemeEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final meme = game.meme;
    final current = meme?.assignments[event.playerId];
    if (meme == null || current == null || !meme.canReroll(event.playerId)) {
      emit(state.copyWith(notice: 'Neu ziehen ist gerade nicht möglich.'));
      return;
    }
    final shown = {
      for (final entry in meme.shownCounts.entries) entry.key: {...entry.value},
    };
    final taken = {
      for (final entry in meme.assignments.entries)
        if (entry.key != event.playerId) entry.value,
    };
    // Streamed (#211): the next candidate the device already holds.
    final queued = _nextCandidate(
      meme,
      event.playerId,
      current: current,
      taken: taken,
      shownToPlayer: shown[event.playerId] ?? const {},
      shownTotal: _memeShownTotal(shown),
    );
    final pick =
        queued.pick ??
        _drawMemeTemplate(
          meme,
          current: current,
          taken: taken,
          used: meme.usedCounts,
          shownToPlayer: shown[event.playerId] ?? const {},
          shownTotal: _memeShownTotal(shown),
        );
    if (pick == null || pick == current) {
      emit(state.copyWith(notice: 'Es gibt keine andere Vorlage.'));
      return;
    }
    final counts = shown.putIfAbsent(event.playerId, () => {});
    counts[pick] = (counts[pick] ?? 0) + 1;
    _memeDrafts.remove(event.playerId);
    emit(
      _publish(
        _withMeme(
          game,
          meme.copyWith(
            assignments: {...meme.assignments, event.playerId: pick},
            rerollQueue: meme.streamed
                ? {...meme.rerollQueue, event.playerId: queued.rest}
                : null,
            rerollsUsed: {
              ...meme.rerollsUsed,
              event.playerId: (meme.rerollsUsed[event.playerId] ?? 0) + 1,
            },
            rerolledCounts: {
              ...meme.rerolledCounts,
              current: (meme.rerolledCounts[current] ?? 0) + 1,
            },
            shownCounts: shown,
          ),
        ),
      ),
    );
  }

  void _onSubmitMeme(SubmitMemeEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final meme = game.meme;
    final assigned = meme?.assignments[event.playerId];
    final template = assigned == null ? null : meme!.templates[assigned];
    if (meme == null ||
        meme.phase != MemePhase.writing ||
        template == null ||
        event.entry.imageId != assigned ||
        meme.entries.containsKey(event.playerId) ||
        event.entry
            .problems(template.effectiveBoxes.length, meme.allowedExtraTexts)
            .isNotEmpty) {
      if (event.done) {
        emit(state.copyWith(notice: 'Das Meme wurde nicht angenommen.'));
      }
      return;
    }
    final entry = event.entry.withAuthor(null);
    if (!event.done) {
      _memeDrafts[event.playerId] = entry;
      return;
    }
    _memeDrafts.remove(event.playerId);
    final suggested = event.suggestBoxes
        ? MemeBoxSuggestion.boxesOf(
            template,
            entry.extras,
            removed: entry.removedBoxes,
            crop: entry.crop,
          )
        : null;
    final next = meme.copyWith(
      entries: {...meme.entries, event.playerId: entry},
      boxSuggestions: suggested == null
          ? null
          : [
              // One suggestion per player and template: the newest.
              for (final known in meme.boxSuggestions)
                if (known.imageId != template.id ||
                    known.playerId != event.playerId)
                  known,
              MemeBoxSuggestion(
                imageId: template.id,
                playerId: event.playerId,
                round: meme.round,
                boxes: suggested,
                crop: entry.cropOn(template),
              ),
            ],
    );
    final everyone = _memeWaitingFor(
      game,
      next,
    ).every(next.entries.containsKey);
    emit(
      _publish(
        everyone ? _closeMemeWriting(game, next) : _withMeme(game, next),
      ),
    );
  }

  void _onCloseMemeWriting(
    CloseMemeWritingEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null || meme.phase != MemePhase.writing) return;
    emit(_publish(_closeMemeWriting(state.game, meme)));
  }

  /// Everybody without a handed in meme hands in the last draft (or the
  /// empty template); then the vote starts in a random order.
  GameState _closeMemeWriting(GameState game, MemeState meme) {
    final entries = {
      for (final MapEntry(key: player, value: imageId)
          in meme.assignments.entries)
        player:
            meme.entries[player] ??
            switch (_memeDrafts[player]) {
              final draft? when draft.imageId == imageId => draft,
              _ => MemeEntry(imageId: imageId),
            },
    };
    _memeDrafts.clear();
    final used = {...meme.usedCounts};
    // A template nobody wrote on is not used (#220).
    final handedIn = {...meme.handedInCounts};
    for (final MapEntry(key: player, value: entry) in entries.entries) {
      if (meme.entries.containsKey(player) || !entry.isUntouched) {
        handedIn[entry.imageId] = (handedIn[entry.imageId] ?? 0) + 1;
      }
    }
    for (final entry in entries.values) {
      used[entry.imageId] = (used[entry.imageId] ?? 0) + 1;
    }
    final order = memeVotingOrder(
      entries.keys,
      _memeRandom,
      lateness: meme.votingLateness,
    );
    final voting = meme.copyWith(
      entries: entries,
      usedCounts: used,
      handedInCounts: handedIn,
      votingOrder: order,
      votingLateness: {
        ...meme.votingLateness,
        for (final (index, author) in order.indexed)
          author:
              (meme.votingLateness[author] ?? 0) +
              memeVotingLateness(index, order.length),
      },
      votingIndex: 0,
      phase: MemePhase.voting,
      deadlineMicros: _memeDeadline(meme, MemePhase.voting),
      votesCompleteAtMicros: null,
      phaseStartedAtMicros: _now(),
    );
    // Alone nobody can rate: straight to the result.
    if (order.length < 2) return _finishMemeRound(game, voting);
    return _withMeme(game, voting);
  }

  void _onRateMeme(RateMemeEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final meme = game.meme;
    final author = meme?.currentAuthorId;
    if (meme == null ||
        author == null ||
        event.votingIndex != meme.votingIndex ||
        author == event.playerId ||
        !meme.assignments.containsKey(event.playerId)) {
      emit(state.copyWith(notice: 'Diese Bewertung zählt nicht.'));
      return;
    }
    final buddy = meme.buddies[event.playerId];
    if (event.buddy && buddy != null && buddy != author) {
      emit(
        state.copyWith(
          notice: 'Der Meme Buddy dieser Runde ist schon vergeben.',
        ),
      );
      return;
    }
    final buddies = {...meme.buddies};
    if (event.buddy) {
      buddies[event.playerId] = author;
    } else if (buddy == author) {
      buddies.remove(event.playerId);
    }
    final next = meme.copyWith(
      votes: {
        ...meme.votes,
        author: {...?meme.votes[author], event.playerId: event.vote},
      },
      buddies: buddies,
    );
    emit(_publish(_withMeme(game, _memeAfterVote(game, next))));
  }

  void _onNextMeme(NextMemeEvent event, Emitter<QuizEngineState> emit) {
    final meme = state.game.meme;
    if (meme == null ||
        meme.phase != MemePhase.voting ||
        (event.votingIndex != null && event.votingIndex != meme.votingIndex)) {
      return;
    }
    emit(_publish(_nextMeme(state.game, meme)));
  }

  GameState _nextMeme(GameState game, MemeState meme) {
    if (meme.votingIndex + 1 < meme.votingOrder.length) {
      return _withMeme(
        game,
        meme.copyWith(
          votingIndex: meme.votingIndex + 1,
          deadlineMicros: _memeDeadline(meme, MemePhase.voting),
          votesCompleteAtMicros: null,
          phaseStartedAtMicros: _now(),
        ),
      );
    }
    return _finishMemeRound(game, meme);
  }

  /// Settles the round: every author gets the points of the ratings
  /// (`memeRoundPoints`), booked like question points.
  GameState _finishMemeRound(GameState game, MemeState meme) {
    final players = meme.votingOrder;
    final voters = players.length - 1;
    final results = <MemeResult>[];
    var scores = game.scores;
    final now = _now();
    for (final author in players) {
      final tally = tallyMeme(
        author,
        meme.votes[author] ?? const {},
        meme.buddies,
      );
      final rated = voters <= 0
          ? 1.0
          : players
                    .where(
                      (other) =>
                          other != author &&
                          ((meme.votes[other]?.containsKey(author) ?? false) ||
                              meme.buddies[author] == other),
                    )
                    .length /
                voters;
      final gaveBuddy = voters <= 0 || meme.buddies.containsKey(author);
      final points = memeRoundPoints(
        tally: tally,
        possibleVoters: voters,
        scoring: meme.scoring,
        ratedShare: rated,
        gaveBuddy: gaveBuddy,
      );
      final entry = meme.entries[author]!;
      final template = meme.templates[entry.imageId];
      final layout = memeEntryLayout(entry, template);
      results.add(
        MemeResult(
          authorId: author,
          // The crop is fixed with the boxes: a later change of the template
          // moves nothing.
          entry: entry.withCrop(layout.crop).withAuthor(author),
          likes: tally.likes,
          neutrals: tally.neutrals,
          dislikes: tally.dislikes,
          buddies: tally.buddies,
          points: points,
          ratedShare: rated,
          gaveBuddy: gaveBuddy,
          boxes: template == null ? const [] : layout.boxes,
          guess: _memeGuessResult(game, meme, author),
          rerollBonus: _memeRerollBonus(game, meme, author, tally),
        ),
      );
      // Somebody the host removed during the vote gets no points any more.
      if (!game.players.containsKey(author)) continue;
      scores = scores.apply(
        playerId: author,
        questionId: memeRoundScoreId(meme.round),
        delta: ScoreDelta(points, reason: 'Meme-Runde ${meme.round}'),
        atHostMicros: now,
      );
    }
    results.sort((a, b) => b.points.compareTo(a.points));
    return game.copyWith(
      scores: _withRerollBonuses(
        _withGuessPoints(scores, meme, results, now),
        meme,
        results,
        now,
      ),
      meme: meme.copyWith(
        phase: MemePhase.roundResult,
        results: results,
        history: [...meme.history, results],
        deadlineMicros: null,
      ),
    );
  }

  void _onMemeDeadline(MemeDeadlineEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final meme = game.meme;
    if (meme == null ||
        game.recoveryPaused ||
        meme.deadlineMicros != event.deadlineMicros) {
      return;
    }
    switch (meme.phase) {
      case MemePhase.writing:
        emit(_publish(_closeMemeWriting(game, meme)));
      case MemePhase.voting:
        // The time ran out: the same short pause as after the last rating,
        // in which late ratings still count; then the next meme.
        emit(
          _publish(
            meme.votesComplete
                ? _nextMeme(game, meme)
                : _withMeme(game, _memeVotesComplete(meme)),
          ),
        );
      case MemePhase.finaleShow:
        emit(_publish(_nextFinaleStep(game, meme)));
      case MemePhase.finaleVote:
        emit(
          _publish(
            meme.votesComplete
                ? _nextFinaleStep(game, meme)
                : _withMeme(game, _memeVotesComplete(meme)),
          ),
        );
      case MemePhase.lobby ||
          MemePhase.roundResult ||
          MemePhase.finaleResult ||
          MemePhase.finished:
        break;
    }
  }

  void _onSetMemeScoring(
    SetMemeScoringEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null || event.scoring.validationErrors.isNotEmpty) {
      emit(state.copyWith(notice: 'Ungültige Punkte für die Bewertungen.'));
      return;
    }
    emit(
      _publish(
        _withMeme(state.game, meme.copyWith(scoring: event.scoring)),
        notice: 'Punkte der Bewertungen geändert.',
      ),
    );
  }

  void _onSetMemeStyle(SetMemeStyleEvent event, Emitter<QuizEngineState> emit) {
    final meme = state.game.meme;
    if (meme == null || meme.style == event.style) return;
    emit(_publish(_withMeme(state.game, meme.copyWith(style: event.style))));
  }

  void _onSetMemeStyleShuffle(
    SetMemeStyleShuffleEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null || meme.shuffleStyle == event.value) return;
    emit(
      _publish(_withMeme(state.game, meme.copyWith(shuffleStyle: event.value))),
    );
  }

  void _onSetMemeNoTimeLimits(
    SetMemeNoTimeLimitsEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null || meme.noTimeLimits == event.value) return;
    final changed = meme.copyWith(noTimeLimits: event.value);
    emit(_publish(_withMeme(state.game, _withMemeClock(changed))));
  }

  void _onSetMemeManualVoting(
    SetMemeManualVotingEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null || meme.manualVoting == event.value) return;
    emit(
      _publish(
        _withMeme(
          state.game,
          // Only the votes and the show before the last one depend on this
          // switch: the clock of the captions keeps running as it was.
          switch (meme.phase) {
            MemePhase.voting || MemePhase.finaleShow || MemePhase.finaleVote =>
              _withMemeClock(meme.copyWith(manualVoting: event.value)),
            _ => meme.copyWith(manualVoting: event.value),
          },
        ),
      ),
    );
  }

  /// Where players get the sets (#161). Guests open the address, so only a
  /// whole `http(s)` one is taken, and only for sets a device can lack.
  void _onSetMemeDownloadLink(
    SetMemeDownloadLinkEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null) return;
    final setId = event.setId;
    if (setId != null && !meme.sets.any((ref) => ref.id == setId)) return;
    final key = setId ?? MemeState.allSetsLink;
    final link = downloadLinkOf(event.link);
    if (link == null && event.link.trim().isNotEmpty) {
      emit(
        state.copyWith(
          notice: 'Bitte eine Adresse mit http:// oder https:// eingeben.',
        ),
      );
      return;
    }
    final links = {...meme.downloadLinks}..remove(key);
    if (link != null) links[key] = link.toString();
    if (links[key] == meme.downloadLinks[key]) return;
    emit(_publish(_withMeme(state.game, meme.copyWith(downloadLinks: links))));
  }

  /// Rounds, times, rerolls and extra texts for the running party (#160):
  /// host settings that override the quiz's values for this session. They
  /// apply at once: a changed time counts from the start of the phase on
  /// stage (the meme being rated), a time already over closes the phase like
  /// any expiry, rerolls and extra texts already used stay.
  void _onSetMemeRoundSettings(
    SetMemeRoundSettingsEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null) return;
    final rounds = event.rounds ?? meme.rounds;
    final writeSeconds = event.writeSeconds ?? meme.writeSeconds;
    final voteSeconds = event.voteSeconds ?? meme.voteSeconds;
    final rerolls = event.rerolls ?? meme.rerolls;
    final extraTexts = event.extraTexts ?? meme.extraTexts;
    final playedRounds = meme.round < 1 ? 1 : meme.round;
    final problem = rounds < playedRounds || rounds > 50
        ? 'Runden: $playedRounds bis 50 (gespielte Runden bleiben).'
        : writeSeconds < 0 || writeSeconds > 3600
        ? 'Zeit zum Beschriften: 0 bis 3600 Sekunden.'
        : voteSeconds < 0 || voteSeconds > 600
        ? 'Zeit pro Bewertung: 0 bis 600 Sekunden.'
        : rerolls < 0 || rerolls > 999
        ? 'Neu ziehen: 0 bis 999 Mal pro Runde.'
        : extraTexts < 0 || extraTexts > 5
        ? 'Eigene Zusatztexte: 0 bis 5.'
        : null;
    if (problem != null) {
      emit(state.copyWith(notice: problem));
      return;
    }
    var changed = meme.copyWith(
      rounds: rounds,
      writeSeconds: writeSeconds,
      voteSeconds: voteSeconds,
      rerolls: rerolls,
      extraTexts: extraTexts,
      // Streamed (#211): the next round is drawn again with the new rerolls.
      upcoming: rerolls != meme.rerolls ? const {} : null,
      extraTextsThisRound:
          meme.phase == MemePhase.writing && extraTexts < meme.allowedExtraTexts
          ? meme.allowedExtraTexts
          : meme.extraTextsThisRound,
    );
    final timesChanged =
        writeSeconds != meme.writeSeconds || voteSeconds != meme.voteSeconds;
    final clocked = switch (meme.phase) {
      MemePhase.writing => true,
      MemePhase.voting || MemePhase.finaleVote => !meme.votesComplete,
      _ => false,
    };
    if (timesChanged && clocked) {
      final seconds = changed.phaseSeconds;
      final start = meme.phaseStartedAtMicros ?? _now();
      changed = changed.copyWith(
        deadlineMicros: seconds == 0 ? null : start + seconds * 1000000,
      );
    }
    emit(
      _publish(
        _withMeme(state.game, changed),
        notice: 'Einstellungen der Meme-Party geändert.',
      ),
    );
  }

  /// [meme] with the clock its settings give the phase on stage now; a
  /// rated meme keeps (or gets) its pause.
  MemeState _withMemeClock(MemeState meme) {
    if (meme.votesComplete &&
        (meme.phase == MemePhase.voting ||
            meme.phase == MemePhase.finaleVote)) {
      return _memeVotesComplete(meme);
    }
    final deadline = _memeDeadline(meme, meme.phase);
    return meme.copyWith(
      deadlineMicros: deadline,
      // A fresh clock: later changes of the time count from here.
      phaseStartedAtMicros: deadline == null
          ? meme.phaseStartedAtMicros
          : _now(),
    );
  }

  /// [meme] after a recovery: its clocks go on with the time they had left
  /// when the game stopped ([delta] later), or start over with [restart].
  MemeState? _resumedMeme(MemeState? meme, int delta, {required bool restart}) {
    if (meme == null) return null;
    int? shift(int? micros) => micros == null ? null : micros + delta;
    final shifted = meme.copyWith(
      deadlineMicros: shift(meme.deadlineMicros),
      votesCompleteAtMicros: shift(meme.votesCompleteAtMicros),
      phaseStartedAtMicros: shift(meme.phaseStartedAtMicros),
    );
    return restart && meme.deadlineMicros != null
        ? _withMemeClock(shifted)
        : shifted;
  }

  void _onReportMemeSets(
    ReportMemeSetsEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null || !state.game.players.containsKey(event.playerId)) {
      return;
    }
    final available = {
      for (final ref in event.available) ref.id: ref.versionId,
    };
    final missing = [
      for (final ref in meme.sets)
        if (available[ref.id] != ref.versionId) ref.id,
    ];
    if (meme.missingSets[event.playerId] case final known?
        when known.length == missing.length && known.every(missing.contains)) {
      return;
    }
    emit(
      _publish(
        _withMeme(
          state.game,
          meme.copyWith(
            missingSets: {...meme.missingSets, event.playerId: missing},
          ),
        ),
      ),
    );
  }

  void _onRateMemeTemplate(
    RateMemeTemplateEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    // Only the template the player is captioning right now.
    if (meme == null ||
        meme.phase != MemePhase.writing ||
        meme.assignments[event.playerId] != event.imageId) {
      return;
    }
    final known = meme.templateVerdicts[event.imageId] ?? const {};
    if (known[event.playerId] == event.verdict) return;
    final verdicts = {...known, event.playerId: ?event.verdict};
    if (event.verdict == null) verdicts.remove(event.playerId);
    emit(
      _publish(
        _withMeme(
          state.game,
          meme.copyWith(
            templateVerdicts: {
              ...meme.templateVerdicts,
              event.imageId: verdicts,
            }..removeWhere((_, value) => value.isEmpty),
          ),
        ),
      ),
    );
  }

  void _onApplyMemeBoxes(
    ApplyMemeBoxesEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    final template = meme?.templates[event.imageId];
    if (meme == null || template == null) return;
    // Texts in progress or on stage belong to the boxes they were written
    // for.
    if (meme.phase == MemePhase.writing || meme.phase == MemePhase.voting) {
      emit(
        state.copyWith(
          notice: 'Textfelder lassen sich erst nach der Runde ändern.',
        ),
      );
      return;
    }
    final changed = template.withLayout(event.boxes, event.crop);
    if (changed.validationErrors.isNotEmpty) {
      emit(state.copyWith(notice: 'Diese Textfelder sind ungültig.'));
      return;
    }
    emit(
      _publish(
        _withMeme(
          state.game,
          meme.copyWith(
            templates: {...meme.templates, event.imageId: changed},
            boxSuggestions: [
              for (final suggestion in meme.boxSuggestions)
                if (suggestion.imageId != event.imageId ||
                    suggestion.crop != changed.crop ||
                    !_sameBoxes(suggestion.boxes, event.boxes))
                  suggestion,
            ],
          ),
        ),
        notice: 'Textfelder der Vorlage übernommen.',
      ),
    );
  }

  bool _sameBoxes(List<MemeTextBox> a, List<MemeTextBox> b) =>
      a.length == b.length && a.indexed.every((e) => e.$2 == b[e.$1]);

  void _onDismissMemeSuggestion(
    DismissMemeSuggestionEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null) return;
    final kept = [
      for (final suggestion in meme.boxSuggestions)
        if (suggestion.imageId != event.imageId ||
            suggestion.playerId != event.playerId)
          suggestion,
    ];
    if (kept.length == meme.boxSuggestions.length) return;
    emit(_publish(_withMeme(state.game, meme.copyWith(boxSuggestions: kept))));
  }

  /// Schedules the end of the current Meme-Party phase.
  void _scheduleMemeTimer(GameState game) {
    _memeTimer?.cancel();
    final deadline = game.meme?.deadlineMicros;
    if (deadline == null || game.recoveryPaused) return;
    final remaining = deadline - _now();
    _memeTimer = _createTimer(
      Duration(microseconds: remaining < 0 ? 0 : remaining),
      () {
        if (!isClosed) add(MemeDeadlineEvent(deadline));
      },
    );
  }
}
