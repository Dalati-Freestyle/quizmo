part of 'quiz_engine_bloc.dart';

/// Lobby and roster: joining, leaving, teams, players, renames and their undo.
extension _RosterRules on QuizEngineBloc {
  void _onKickPlayer(KickPlayerEvent event, Emitter<QuizEngineState> emit) {
    if (!state.game.players.containsKey(event.playerId)) return;
    resumeTokenHashes.remove(event.playerId);
    if (event.ban) access.ban(event.playerId);
    emit(
      _publish(
        _removePlayer(
          _handOverPoints(state.game, event.playerId),
          event.playerId,
        ),
      ),
    );
    if (state.game.round.status.acceptsInput &&
        state.game.round.buzzerQueue.isNotEmpty) {
      add(const LockBuzzerEvent());
    }
    _closeWhenNobodyIsMissing(emit);
  }

  /// After a player was removed, merged or moved: answers, memes or ratings
  /// that only waited for them close as if everybody was done (#225).
  void _closeWhenNobodyIsMissing(Emitter<QuizEngineState> emit) {
    final game = state.game;
    if (game.meme != null) {
      final after = _memeAfterRemoval(game);
      if (!identical(after, game)) emit(_publish(after));
    } else if (game.round.status == RoundStatus.acceptingAnswers &&
        !(game.poker?.betting ?? false) &&
        game.round.answerDeadlineMicros == null &&
        _everyoneAnswered(game)) {
      _closeAnswered(game, emit);
    }
  }

  void _onMergePlayers(MergePlayersEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final source = game.players[event.sourcePlayerId];
    final target = game.players[event.targetPlayerId];
    if (source == null ||
        target == null ||
        source.isConnected ||
        !target.isConnected ||
        source.id == target.id) {
      return;
    }
    final answers = {...game.round.answers};
    final answerVerdicts = {...game.round.answerVerdicts};
    final acceptedElapsed = {...game.round.acceptedElapsedMicros}
      ..remove(source.id);
    final answer = answers.remove(source.id);
    final replacedAnswers = [
      for (final earlier in game.round.replacedAnswers)
        earlier.playerId == source.id
            ? earlier.withPlayerId(target.id)
            : earlier,
    ];
    final sourceVerdict = answerVerdicts.remove(source.id);
    if (answer != null && !answers.containsKey(target.id)) {
      answers[target.id] = answer.withPlayerId(target.id);
      answerVerdicts.remove(target.id);
      if (sourceVerdict != null) answerVerdicts[target.id] = sourceVerdict;
      final elapsed = game.round.acceptedElapsedMicros[source.id];
      if (elapsed != null) acceptedElapsed[target.id] = elapsed;
    }
    final totals = {...game.scores.byPlayer}..remove(source.id);
    totals[target.id] =
        game.scores.scoreOf(source.id) + game.scores.scoreOf(target.id);
    final history = game.scores.history
        .map(
          (e) => e.playerId != source.id
              ? e
              : ScoreEvent(
                  playerId: target.id,
                  questionId: e.questionId,
                  points: e.points,
                  reason: e.reason,
                  atHostMicros: e.atHostMicros,
                ),
        )
        .toList();
    final cleaned = _removePlayer(game, source.id);
    final queue = <String, BuzzerPress>{};
    for (final press in game.round.buzzerQueue) {
      final migrated = press.playerId == source.id
          ? press.withPlayerId(target.id)
          : press;
      final previous = queue[migrated.playerId];
      if (previous == null ||
          migrated.hostTimestampMicros < previous.hostTimestampMicros) {
        queue[migrated.playerId] = migrated;
        final elapsed = game.round.acceptedElapsedMicros[press.playerId];
        if (elapsed != null) acceptedElapsed[migrated.playerId] = elapsed;
      }
    }
    final orderedQueue = queue.values.toList()
      ..sort((a, b) => a.hostTimestampMicros.compareTo(b.hostTimestampMicros));
    emit(
      _publish(
        cleaned.copyWith(
          scores: game.scores.copyWith(byPlayer: totals, history: history),
          round: cleaned.round.copyWith(
            answers: answers,
            replacedAnswers: replacedAnswers,
            acceptedElapsedMicros: acceptedElapsed,
            answerVerdicts: answerVerdicts,
            buzzerQueue: orderedQueue,
            status: game.round.status,
            activePlayerId: game.round.activePlayerId == source.id
                ? target.id
                : game.round.activePlayerId,
            lockedOutPlayerIds: {
              ...cleaned.round.lockedOutPlayerIds,
              if (game.round.lockedOutPlayerIds.contains(source.id)) target.id,
            },
          ),
          meme: cleaned.meme?.withPlayerMerged(source.id, target.id),
        ),
      ),
    );
    _closeWhenNobodyIsMissing(emit);
  }

  GameState _removePlayer(GameState game, String id) {
    final players = {...game.players}..remove(id);
    final totals = {...game.scores.byPlayer}..remove(id);
    final answers = {...game.round.answers}..remove(id);
    final activeRemoved = game.round.activePlayerId == id;
    return game.copyWith(
      players: players,
      playerOrder: game.playerOrder.where((p) => p != id).toList(),
      jeopardy: game.jeopardy?.copyWith(
        currentTeamId:
            game.mode is SoloMode &&
                game.jeopardy?.currentTeamId == id &&
                !(game.jeopardy?.hasActiveQuestion ?? false)
            ? game.selectionOrder.where((p) => p != id).firstOrNull
            : game.jeopardy?.currentTeamId,
        pendingPickQuestionId: game.jeopardy?.pendingPickPlayerId == id
            ? null
            : game.jeopardy?.pendingPickQuestionId,
        pendingPickPlayerId: game.jeopardy?.pendingPickPlayerId == id
            ? null
            : game.jeopardy?.pendingPickPlayerId,
      ),
      scores: game.scores.copyWith(
        byPlayer: totals,
        history: game.scores.history.where((e) => e.playerId != id).toList(),
      ),
      round: game.round.copyWith(
        answers: answers,
        replacedAnswers: [
          for (final answer in game.round.replacedAnswers)
            if (answer.playerId != id) answer,
        ],
        acceptedElapsedMicros: {...game.round.acceptedElapsedMicros}
          ..remove(id),
        answerVerdicts: {...game.round.answerVerdicts}..remove(id),
        buzzerQueue: game.round.buzzerQueue
            .where((e) => e.playerId != id)
            .toList(),
        lockedOutPlayerIds: {...game.round.lockedOutPlayerIds}..remove(id),
        activePlayerId: activeRemoved ? null : game.round.activePlayerId,
        status: activeRemoved && game.round.status == RoundStatus.locked
            ? RoundStatus.acceptingAnswers
            : game.round.status,
      ),
    );
  }

  // ---------------------------------------------------------------- lobby ---

  void _onPlayerJoined(PlayerJoinedEvent event, Emitter<QuizEngineState> emit) {
    var game = state.game;
    if (event.createdTeam case final team?) {
      if (game.players.containsKey(event.player.id) ||
          game.teams.containsKey(team.id) ||
          event.player.teamId != team.id ||
          team.name.trim().isEmpty ||
          team.name.trim().length > 60) {
        return;
      }
      game = game.copyWith(
        teams: {...game.teams, team.id: team},
        poker: game.poker?.copyWith(
          chips: {...game.poker!.chips, team.id: game.poker!.startingChips},
        ),
        jeopardy: game.jeopardy?.currentTeamId == null
            ? game.jeopardy?.copyWith(currentTeamId: team.id)
            : game.jeopardy,
      );
    }
    if (event.player.teamId != null &&
        !game.teams.containsKey(event.player.teamId)) {
      return;
    }
    final existing = game.players[event.player.id];
    final player = existing == null
        ? event.player
        : existing.copyWith(
            name: event.player.name,
            teamId: existing.teamId,
            isConnected: true,
            clockOffsetMicros: event.player.clockOffsetMicros,
            roundTripMicros: event.player.roundTripMicros,
          );

    var updated = game.copyWith(
      players: {...game.players, player.id: player},
      scores: game.scores.withParticipant(player.id),
    );
    if (updated.jeopardy != null &&
        !updated.jeopardy!.hasActiveQuestion &&
        updated.jeopardy!.pendingDailyDoubleId == null &&
        updated.jeopardy!.pendingPickQuestionId == null &&
        updated.completedQuestionIds.isEmpty &&
        (game.players.isEmpty || updated.jeopardy!.currentTeamId == null)) {
      updated = updated.copyWith(
        jeopardy: updated.jeopardy!.copyWith(
          currentTeamId: updated.selectionOrder.firstOrNull,
        ),
      );
    }
    emit(_publish(updated, notice: '${player.name} joined.'));
  }

  void _onPlayerLeft(PlayerLeftEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final player = game.players[event.playerId];
    if (player == null || !player.isConnected) return;

    emit(
      _publish(
        game.copyWith(
          players: {
            ...game.players,
            player.id: player.copyWith(isConnected: false),
          },
        ),
        notice: '${player.name} left.',
      ),
    );
  }

  void _onRenameTeam(RenameTeamEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final player = game.players[event.playerId];
    final team = game.teams[player?.teamId];
    final name = cleanDisplayName(event.name);
    if (player == null ||
        !player.isConnected ||
        team == null ||
        displayNameProblem(name) != null ||
        name == team.name) {
      return;
    }
    final now = hostNowMicros;
    if (game.teamRenameBlock(team.id, now) case final block?) {
      emit(state.copyWith(notice: block.message));
      return;
    }
    emit(
      _publish(
        game.copyWith(
          teams: {
            ...game.teams,
            team.id: Team(id: team.id, name: name, colorValue: team.colorValue),
          },
          rosterLog: [
            ...game.rosterLog,
            RosterChange(
              kind: RosterChangeKind.teamRenamed,
              atHostMicros: now,
              subjectId: team.id,
              before: team.name,
              after: name,
            ),
          ],
        ),
        notice: 'Team „${team.name}“ heißt jetzt „$name“.',
      ),
    );
  }

  // ------------------------------------------------------ roster (#79) ---

  GameState _logRoster(GameState game, RosterChange change) {
    final logged = game.copyWith(rosterLog: [...game.rosterLog, change]);
    // Remembered for "Rückgängig" until the game moves on (#79).
    _rosterUndo = (
      before: state.game,
      change: change,
      logLength: logged.rosterLog.length,
      roundStart: logged.round.startedAtHostMicros,
      roundStatus: logged.round.status,
      completed: logged.completedQuestionIds.length,
      history: logged.scores.history.length,
      corrections: logged.corrections.length,
      teamIds: logged.teams.keys.toSet(),
    );
    return logged;
  }

  void _onUndoRosterChange(
    UndoRosterChangeEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final undo = _rosterUndo;
    if (undo == null || undoableRosterChange == null) {
      emit(
        state.copyWith(
          notice:
              'Die letzte Änderung lässt sich nicht mehr rückgängig machen.',
        ),
      );
      return;
    }
    _rosterUndo = null;
    final before = undo.before;
    final game = state.game;
    final id = undo.change.subjectId;
    // Names, colours and new teams can change while a question runs: only
    // that change is taken back, never the stakes, picks or jokers since.
    final restored = switch (undo.change.kind) {
      RosterChangeKind.teamRenamed || RosterChangeKind.teamRecolored =>
        game.copyWith(teams: {...game.teams, id: ?before.teams[id]}),
      RosterChangeKind.playerRenamed => game.copyWith(
        players: {
          ...game.players,
          id: ?game.players[id]?.copyWith(name: before.players[id]?.name),
        },
      ),
      RosterChangeKind.teamCreated => _withoutCreatedTeam(game, before, id),
      RosterChangeKind.teamRemoved ||
      RosterChangeKind.teamsMerged ||
      RosterChangeKind.teamsDrawn => _withFormerTeams(
        game,
        before,
        // Teams players founded since the change stay.
        founded: {
          for (final team in game.teams.values)
            if (!undo.teamIds.contains(team.id)) team.id: team,
        },
      ),
    };
    emit(
      _publish(
        restored.copyWith(rosterLog: before.rosterLog),
        notice: 'Letzte Änderung zurückgenommen.',
      ),
    );
  }

  /// [game] without the new team [id]; its members go back to the team they
  /// had [before].
  GameState _withoutCreatedTeam(GameState game, GameState before, String id) {
    final removed = _withoutTeam(game, id, merge: false);
    return removed.copyWith(
      players: {
        for (final player in removed.players.values)
          player.id:
              game.players[player.id]!.teamId == id &&
                  removed.teams.containsKey(before.players[player.id]?.teamId)
              ? player.copyWith(teamId: before.players[player.id]!.teamId)
              : player,
      },
    );
  }

  /// [game] with the teams, scores and format state from [before] teams were
  /// removed, merged or drawn (between questions only), plus the teams
  /// [founded] since. Connections and clock sync stay as they are now.
  GameState _withFormerTeams(
    GameState game,
    GameState before, {
    required Map<String, Team> founded,
  }) {
    final teams = {...before.teams, ...founded};
    var scores = before.scores;
    for (final id in game.players.keys) {
      scores = scores.withParticipant(id);
    }
    return game.copyWith(
      teams: teams,
      players: {
        for (final player in game.players.values)
          player.id: player.copyWith(
            teamId: before.players.containsKey(player.id)
                ? before.players[player.id]!.teamId
                : teams.containsKey(player.teamId)
                ? player.teamId
                : null,
          ),
      },
      scores: scores,
      poker: before.poker?.copyWith(
        stakeVisibility: game.poker?.stakeVisibility,
        chips: {
          ...before.poker!.chips,
          for (final id in founded.keys) id: ?game.poker?.chips[id],
        },
      ),
      jeopardy: before.jeopardy,
      jokers: before.jokers,
    );
  }

  void _onAdminRenameTeam(
    AdminRenameTeamEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    final team = game.teams[event.teamId];
    final name = cleanDisplayName(event.name);
    if (team == null || displayNameProblem(name) != null || name == team.name) {
      return;
    }
    emit(
      _publish(
        _logRoster(
          game.copyWith(
            teams: {
              ...game.teams,
              team.id: Team(
                id: team.id,
                name: name,
                colorValue: team.colorValue,
              ),
            },
          ),
          RosterChange(
            kind: RosterChangeKind.teamRenamed,
            atHostMicros: _now(),
            subjectId: team.id,
            before: team.name,
            after: name,
            byHost: true,
          ),
        ),
        notice: 'Team „${team.name}“ heißt jetzt „$name“.',
      ),
    );
  }

  void _onRecolorTeam(RecolorTeamEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final team = game.teams[event.teamId];
    if (team == null || team.colorValue == event.color.argb) return;
    emit(
      _publish(
        _logRoster(
          game.copyWith(
            teams: {
              ...game.teams,
              team.id: Team(
                id: team.id,
                name: team.name,
                colorValue: event.color.argb,
              ),
            },
          ),
          RosterChange(
            kind: RosterChangeKind.teamRecolored,
            atHostMicros: _now(),
            subjectId: team.id,
            before: TeamColor.nearest(team.colorValue).name,
            after: team.name,
            byHost: true,
          ),
        ),
      ),
    );
  }

  void _onCreateTeam(CreateTeamEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final name = cleanDisplayName(event.name);
    final id = event.teamId ?? newId('team');
    if (displayNameProblem(name) != null || game.teams.containsKey(id)) {
      return;
    }
    final used = {for (final team in game.teams.values) team.colorValue};
    final color = TeamColor.values.firstWhere(
      (color) => !used.contains(color.argb),
      orElse: () => TeamColor.forIndex(game.teams.length),
    );
    final team = Team(id: id, name: name, colorValue: color.argb);
    emit(
      _publish(
        _logRoster(
          game.copyWith(
            teams: {...game.teams, id: team},
            poker: game.poker?.copyWith(
              chips: {...game.poker!.chips, id: game.poker!.startingChips},
            ),
            jeopardy: game.jeopardy?.currentTeamId == null
                ? game.jeopardy?.copyWith(currentTeamId: id)
                : game.jeopardy,
          ),
          RosterChange(
            kind: RosterChangeKind.teamCreated,
            atHostMicros: _now(),
            subjectId: id,
            after: name,
            byHost: true,
          ),
        ),
        notice: 'Team „${team.name}“ angelegt.',
      ),
    );
  }

  /// Whether teams may be removed or merged now: only between questions,
  /// never while a board pick or a poker betting phase waits.
  bool get _mayRestructureTeams {
    final game = state.game;
    return state.canStartRound &&
        game.jeopardy?.pendingPickQuestionId == null &&
        game.jeopardy?.pendingDailyDoubleId == null &&
        !(game.poker?.betting ?? false);
  }

  /// [game] without team [teamId]: its members move to [moveTo] (or play
  /// solo), and every reference to the team in format and joker state is
  /// dropped or handed to [moveTo] as [merge] says.
  GameState _withoutTeam(
    GameState game,
    String teamId, {
    String? moveTo,
    required bool merge,
  }) {
    var scores = game.scores;
    // Members' points stay with the team they were earned for (team mode),
    // so that they move or vanish together with it.
    if (game.mode is TeamMode && game.poker == null) {
      for (final player in game.players.values) {
        if (player.teamId != teamId) continue;
        scores = scores.handOverToTeam(
          playerId: player.id,
          teamId: teamId,
          atHostMicros: _now(),
        );
      }
    }
    scores = scores.withoutTeam(teamId, into: merge ? moveTo : null);
    final poker = game.poker;
    final jeopardy = game.jeopardy;
    final jokers = game.jokers;
    final current = jeopardy?.currentTeamId;
    final remainingIds = game.teams.keys.where((id) => id != teamId).toList();
    return game.copyWith(
      teams: {...game.teams}..remove(teamId),
      players: {
        for (final player in game.players.values)
          player.id: player.teamId == teamId
              ? player.copyWith(teamId: moveTo)
              : player,
      },
      scores: scores,
      poker: poker == null
          ? null
          : () {
              final chips = {...poker.chips};
              final moved = chips.remove(teamId) ?? 0;
              if (merge && moveTo != null) {
                chips[moveTo] = (chips[moveTo] ?? 0) + moved;
              }
              final eliminations = {...poker.eliminations}..remove(teamId);
              // A team that is back in the game is no longer out.
              if (moveTo != null && (chips[moveTo] ?? 0) > 0) {
                eliminations.remove(moveTo);
              }
              return poker.copyWith(
                chips: chips,
                wagers: {...poker.wagers}..remove(teamId),
                settledTeamIds: {...poker.settledTeamIds}..remove(teamId),
                eliminations: eliminations,
              );
            }(),
      jeopardy: jeopardy?.copyWith(
        turnOrder: [
          for (final id in jeopardy.turnOrder)
            if (id != teamId) id,
        ],
        currentTeamId: current != teamId
            ? current
            : moveTo ?? remainingIds.firstOrNull,
      ),
      jokers: jokers == null
          ? null
          : JokerState(
              jokers: jokers.jokers,
              // Only plays of the revealed question can be left; they are
              // settled and only shown, so those of the team go with it.
              plays: [
                for (final play in jokers.plays)
                  if (!play.teamIds.contains(teamId)) play,
              ],
              used: _mergedJokerUses(jokers, teamId, merge ? moveTo : null),
            ),
    );
  }

  /// Joker uses without [teamId]; a merge [into] another team keeps the
  /// higher count of each joker, so the merged team never gains a use.
  Map<String, Map<String, int>> _mergedJokerUses(
    JokerState jokers,
    String teamId,
    String? into,
  ) {
    final used = {...jokers.used}..remove(teamId);
    if (into == null) return used;
    final merged = <String, int>{};
    for (final joker in jokers.jokers) {
      final mine = jokers.used[into]?[joker.id] ?? 0;
      final theirs = jokers.used[teamId]?[joker.id] ?? 0;
      final count = mine > theirs ? mine : theirs;
      if (count > 0) merged[joker.id] = count;
    }
    if (merged.isEmpty) {
      used.remove(into);
    } else {
      used[into] = merged;
    }
    return used;
  }

  void _onRemoveTeam(RemoveTeamEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final team = game.teams[event.teamId];
    final target = event.moveToTeamId;
    if (team == null ||
        target == team.id ||
        (target != null && !game.teams.containsKey(target))) {
      return;
    }
    final hasMembers = game.players.values.any((p) => p.teamId == team.id);
    if (game.poker != null && hasMembers && target == null) return;
    if (!_mayRestructureTeams) {
      emit(
        state.copyWith(
          notice: 'Teams lassen sich nur zwischen den Fragen löschen oder zusammenlegen.',
        ),
      );
      return;
    }
    emit(
      _publish(
        _logRoster(
          _withoutTeam(game, team.id, moveTo: target, merge: false),
          RosterChange(
            kind: RosterChangeKind.teamRemoved,
            atHostMicros: _now(),
            subjectId: team.id,
            before: team.name,
            after: game.teams[target]?.name,
            targetId: target,
            byHost: true,
          ),
        ),
        notice: 'Team „${team.name}“ gelöscht.',
      ),
    );
  }

  void _onMergeTeams(MergeTeamsEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final source = game.teams[event.sourceTeamId];
    final target = game.teams[event.targetTeamId];
    if (source == null || target == null || source.id == target.id) return;
    if (!_mayRestructureTeams) {
      emit(
        state.copyWith(
          notice: 'Teams lassen sich nur zwischen den Fragen löschen oder zusammenlegen.',
        ),
      );
      return;
    }
    // Without adding, the target keeps exactly its own points: the members of
    // the source hand their points to the source, which then vanishes.
    emit(
      _publish(
        _logRoster(
          _withoutTeam(
            game,
            source.id,
            moveTo: target.id,
            merge: event.addScores,
          ),
          RosterChange(
            kind: RosterChangeKind.teamsMerged,
            atHostMicros: _now(),
            subjectId: source.id,
            before: source.name,
            after: target.name,
            targetId: target.id,
            byHost: true,
          ),
        ),
        notice: 'Team „${source.name}“ in „${target.name}“ zusammengelegt.',
      ),
    );
  }

  /// The drawn teams (#166). Points and chips stay with the teams they were
  /// earned for, like when a player changes the team by hand; new teams start
  /// with the starting chips.
  void _onDrawTeams(DrawTeamsEvent event, Emitter<QuizEngineState> emit) {
    var game = state.game;
    final drawn = [for (final team in event.teams) ...team.playerIds];
    if (event.teams.length < 2 ||
        drawn.toSet().length != drawn.length ||
        event.teams.any(
          (team) => team.teamId == null
              ? displayNameProblem(team.name) != null
              : !game.teams.containsKey(team.teamId),
        )) {
      return;
    }
    if (!_mayRestructureTeams) {
      emit(
        state.copyWith(
          notice: 'Teams lassen sich nur zwischen den Fragen auslosen.',
        ),
      );
      return;
    }
    final teams = {...game.teams};
    final chips = {...?game.poker?.chips};
    final moves = <String, String>{};
    for (final team in event.teams) {
      final id = team.teamId ?? newId('team');
      if (team.teamId == null) {
        teams[id] = Team(id: id, name: team.name, colorValue: team.colorValue);
        if (game.poker case final poker?) chips[id] = poker.startingChips;
      }
      for (final playerId in team.playerIds) {
        // Somebody who left since the preview is simply no longer there.
        if (game.players.containsKey(playerId)) moves[playerId] = id;
      }
    }
    for (final MapEntry(key: playerId, value: teamId) in moves.entries) {
      if (game.players[playerId]!.teamId != teamId) {
        game = _handOverPoints(game, playerId);
      }
    }
    game = game.copyWith(
      teams: teams,
      poker: game.poker?.copyWith(chips: chips),
      players: {
        for (final player in game.players.values)
          player.id: moves.containsKey(player.id)
              ? player.copyWith(teamId: moves[player.id])
              : player,
      },
    );
    final drawnIds = moves.values.toSet();
    final removed = [
      if (!event.keepTeams)
        for (final team in state.game.teams.values)
          if (!drawnIds.contains(team.id) &&
              !game.players.values.any((player) => player.teamId == team.id))
            team,
    ];
    for (final team in removed) {
      game = _withoutTeam(game, team.id, merge: false);
    }
    emit(
      _publish(
        _logRoster(
          game.copyWith(
            jeopardy: game.jeopardy?.currentTeamId == null
                ? game.jeopardy?.copyWith(currentTeamId: drawnIds.firstOrNull)
                : game.jeopardy,
            rosterLog: [
              ...game.rosterLog,
              // The names of removed teams stay known to the protocol.
              for (final team in removed)
                RosterChange(
                  kind: RosterChangeKind.teamRemoved,
                  atHostMicros: _now(),
                  subjectId: team.id,
                  before: team.name,
                  byHost: true,
                ),
            ],
          ),
          RosterChange(
            kind: RosterChangeKind.teamsDrawn,
            atHostMicros: _now(),
            subjectId: '',
            after: '${event.teams.length}',
            byHost: true,
          ),
        ),
        notice: '${event.teams.length} Teams ausgelost.',
      ),
    );
  }

  void _onRenamePlayer(RenamePlayerEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final player = game.players[event.playerId];
    final name = cleanDisplayName(event.name);
    if (player == null ||
        displayNameProblem(name) != null ||
        name == player.name) {
      return;
    }
    emit(
      _publish(
        _logRoster(
          game.copyWith(
            players: {
              ...game.players,
              player.id: player.copyWith(name: name),
            },
          ),
          RosterChange(
            kind: RosterChangeKind.playerRenamed,
            atHostMicros: _now(),
            subjectId: player.id,
            before: player.name,
            after: name,
            byHost: true,
          ),
        ),
        notice: 'Spieler „${player.name}“ heißt jetzt „$name“.',
      ),
    );
  }

  void _onTimeSync(TimeSyncEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final player = game.players[event.playerId];
    if (player == null) return;
    // Only shown on the host: presses carry the offset of their device. Tiny
    // changes would send the whole room a new state for nothing.
    if (player.isClockSynced &&
        player.clockUnsure == event.clockUnsure &&
        (player.clockOffsetMicros - event.clockOffsetMicros).abs() < 1000 &&
        (player.roundTripMicros - event.roundTripMicros).abs() < 2000) {
      return;
    }

    emit(
      _publish(
        game.copyWith(
          players: {
            ...game.players,
            player.id: player.copyWith(
              clockUnsure: event.clockUnsure,
              clockOffsetMicros: event.clockOffsetMicros,
              roundTripMicros: event.roundTripMicros,
            ),
          },
        ),
      ),
    );
  }

  void _onAssignTeam(AssignTeamEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final player = game.players[event.playerId];
    if (player == null) return;
    if (game.poker != null &&
        (!(state.canStartRound || game.poker!.betting) ||
            !game.teams.containsKey(event.teamId))) {
      return;
    }

    // Points earned so far stay with the team they were earned for.
    final handedOver = player.teamId == event.teamId
        ? game
        : _handOverPoints(game, player.id);
    emit(
      _publish(
        handedOver.copyWith(
          players: {
            ...game.players,
            player.id: player.copyWith(teamId: event.teamId),
          },
        ),
      ),
    );
    if (player.teamId != event.teamId) _closeWhenNobodyIsMissing(emit);
  }

  /// Cancels a round that is not revealed yet, for an early end of the game:
  /// nothing is scored, the question stays unplayed, reserved poker stakes go
  /// back to the teams and pending board picks are dropped.
  GameState _cancelRunningRound(GameState game) {
    final poker = game.poker;
    final jeopardy = game.jeopardy;
    final running =
        game.round.question != null &&
        game.round.status != RoundStatus.revealed;
    // Jokers of a cancelled question are given back, including their price.
    var jokers = game.jokers;
    final refunds = <String, int>{};
    if (running && jokers != null) {
      for (final play in jokers.plays) {
        jokers = jokers!.withoutPlay(play);
        refunds[play.teamId] = (refunds[play.teamId] ?? 0) + play.paidChips;
      }
    }
    final round = game.round;
    return game.copyWith(
      meme: game.meme?.cancelled(),
      round: running ? RoundState.idle : round,
      // A cancelled question was never scored, so report, protocol and
      // awards do not judge its answers. Verdicts at the buzzer already gave
      // their points and stay.
      reportRounds: running && round.buzzerVerdicts.isEmpty
          ? [
              for (final record in game.reportRounds)
                if (record.round.question?.id != round.question?.id ||
                    record.round.startedAtHostMicros !=
                        round.startedAtHostMicros ||
                    record.round.status == RoundStatus.revealed)
                  record,
            ]
          : game.reportRounds,
      jokers: jokers,
      poker: poker == null || game.round.status == RoundStatus.revealed
          ? poker
          : poker.copyWith(
              questionHidden: false,
              category: null,
              chips: {
                for (final entry in poker.chips.entries)
                  entry.key:
                      (poker.settledTeamIds.contains(entry.key)
                          ? entry.value
                          : entry.value + (poker.wagers[entry.key] ?? 0)) +
                      (refunds[entry.key] ?? 0),
              },
              wagers: const {},
              betting: false,
            ),
      jeopardy: jeopardy?.copyWith(
        pendingDailyDoubleId: null,
        pendingPickQuestionId: null,
        pendingPickPlayerId: null,
        activePoints: running ? null : jeopardy.activePoints,
        isStealRound: running ? false : jeopardy.isStealRound,
      ),
    );
  }

  /// With teams, the points of [playerId] stay with their current team
  /// before they leave it (team change or removal).
  GameState _handOverPoints(GameState game, String playerId) {
    final teamId = game.players[playerId]?.teamId;
    if (game.mode is! TeamMode ||
        game.poker != null ||
        teamId == null ||
        !game.teams.containsKey(teamId)) {
      return game;
    }
    return game.copyWith(
      scores: game.scores.handOverToTeam(
        playerId: playerId,
        teamId: teamId,
        atHostMicros: _now(),
      ),
    );
  }

  /// [game] scored in [mode]; the turn on a board stays with the same people.
  GameState _withMode(GameState game, GameMode mode) {
    final updated = game.copyWith(mode: mode);
    final jeopardy = game.jeopardy;
    if (jeopardy == null) return updated;
    final turn = jeopardy.currentTeamId;
    final ids = updated.participantIds;
    final next = ids.contains(turn)
        ? turn
        : switch (mode) {
            TeamMode() => game.players[turn]?.teamId,
            SoloMode() =>
              game.orderedPlayerIds
                  .where((id) => game.players[id]!.teamId == turn)
                  .firstOrNull,
          };
    return updated.copyWith(
      jeopardy: jeopardy.copyWith(
        turnOrder: const [],
        currentTeamId: ids.contains(next) ? next : ids.firstOrNull,
      ),
    );
  }

  /// Teams made in the lobby of a quiz without teams count as teams as soon
  /// as everybody has one, without the host switching the scoring.
  ///
  /// Before the first question it also goes back when somebody plays alone;
  /// later only when no team is left, so nobody who joins late can break up
  /// the teams. Never while a question or a board pick is open.
  GameState _withModeOfTeams(GameState game) {
    if (!_modeFollowsTeams ||
        game.recoveryPaused ||
        game.isFinished ||
        (game.round.status != RoundStatus.idle &&
            game.round.status != RoundStatus.revealed) ||
        game.jeopardy?.pendingPickQuestionId != null ||
        game.jeopardy?.pendingDailyDoubleId != null) {
      return game;
    }
    final untouched =
        game.round.status == RoundStatus.idle &&
        game.completedQuestionIds.isEmpty;
    // Lives already lost belong to people, not to their teams.
    if (game.knockout != null && !untouched) return game;
    final people = [
      for (final player in game.players.values)
        if (player.isConnected || game.scores.scoreOf(player.id) != 0) player,
    ];
    final teamGame =
        people.isNotEmpty &&
        people.every((player) => game.teams.containsKey(player.teamId));
    if (game.mode is SoloMode) {
      return teamGame ? _withMode(game, const TeamMode()) : game;
    }
    if (untouched ? !teamGame : game.teams.isEmpty) {
      return _withMode(game, const SoloMode());
    }
    final turn = game.jeopardy?.currentTeamId;
    return turn == null || game.participantIds.contains(turn)
        ? game
        : _withMode(game, game.mode);
  }

  void _onChangeGameMode(
    ChangeGameModeEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    if (state.game.poker != null ||
        !state.canStartRound ||
        state.game.jeopardy?.pendingPickQuestionId != null ||
        state.game.jeopardy?.pendingDailyDoubleId != null) {
      return;
    }
    _modeFollowsTeams = false;
    emit(
      _publish(
        _withMode(state.game, event.mode),
        notice: 'Mode switched to ${event.mode.label}.',
      ),
    );
  }
}
