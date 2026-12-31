part of 'quiz_engine_bloc.dart';

/// Meme pictures from the LAN host (experimental, #211): while
/// [MemeState.streamed], every player is dealt in, and the templates of the
/// next round (the own one and the reroll candidates) are drawn ahead, so a
/// device without the sets loads them before they are needed. Without the
/// switch nothing here runs and the party deals as before.
extension _MemeStreamRules on QuizEngineBloc {
  /// How many reroll candidates are drawn at once.
  static const _candidatesAtOnce = 12;

  void _onSetMemeStreaming(
    SetMemeStreamingEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null || meme.streamed == event.streamed) return;
    emit(
      _publish(
        _withMeme(
          state.game,
          meme.copyWith(
            streamed: event.streamed,
            upcoming: const {},
            rerollQueue: const {},
          ),
        ),
      ),
    );
  }

  /// Draws the next round's templates for every player who has none yet
  /// (called by `_publish`): in the lobby, the vote and the round result,
  /// while rounds are left.
  GameState _withMemeQueues(GameState game) {
    final meme = game.meme;
    if (meme == null || !meme.streamed) return game;
    final drawsAhead =
        meme.round < meme.rounds &&
        switch (meme.phase) {
          MemePhase.lobby || MemePhase.voting || MemePhase.roundResult => true,
          MemePhase.writing ||
          MemePhase.finaleShow ||
          MemePhase.finaleVote ||
          MemePhase.finaleResult ||
          MemePhase.finished => false,
        };
    final players = game.orderedPlayerIds;
    final upcoming = {
      for (final entry in meme.upcoming.entries)
        if (drawsAhead && players.contains(entry.key)) entry.key: entry.value,
    };
    if (drawsAhead) {
      final shown = {
        for (final entry in meme.shownCounts.entries)
          entry.key: {...entry.value},
      };
      for (final player in players) {
        if (upcoming.containsKey(player)) continue;
        final queue = _drawMemeQueue(
          meme,
          shownToPlayer: shown[player] ?? const {},
          shownTotal: _memeShownTotal(shown),
          avoid: {for (final other in upcoming.values) ?other.firstOrNull},
          count: 1 + math.min(meme.rerolls, _candidatesAtOnce),
        );
        if (queue.isNotEmpty) upcoming[player] = queue;
      }
    }
    if (_sameQueues(upcoming, meme.upcoming)) return game;
    return _withMeme(game, meme.copyWith(upcoming: upcoming));
  }

  bool _sameQueues(Map<String, List<String>> a, Map<String, List<String>> b) {
    if (a.length != b.length) return false;
    for (final MapEntry(:key, :value) in a.entries) {
      final other = b[key];
      if (other == null || other.length != value.length) return false;
      for (var i = 0; i < value.length; i++) {
        if (other[i] != value[i]) return false;
      }
    }
    return true;
  }

  /// Up to [count] different templates, drawn by the usual rules as if each
  /// were shown to the player in turn; the first avoids [avoid] (the other
  /// players' templates of the round).
  List<String> _drawMemeQueue(
    MemeState meme, {
    required Map<String, int> shownToPlayer,
    required Map<String, int> shownTotal,
    Set<String> avoid = const {},
    List<String> after = const [],
    String? current,
    required int count,
  }) {
    final queue = <String>[];
    final seen = {...shownToPlayer};
    final total = {...shownTotal};
    var last = current;
    for (var i = 0; i < count; i++) {
      final pick = _drawMemeTemplate(
        meme,
        current: last,
        taken: {...avoid, ...after, ...queue},
        used: meme.usedCounts,
        shownToPlayer: seen,
        shownTotal: total,
      );
      if (pick == null || queue.contains(pick) || after.contains(pick)) break;
      queue.add(pick);
      seen[pick] = (seen[pick] ?? 0) + 1;
      total[pick] = (total[pick] ?? 0) + 1;
      last = pick;
    }
    return queue;
  }

  /// The template of [player] for the round that starts, from its queue when
  /// that is still possible; the rest of the queue becomes its candidates.
  ({String? pick, List<String> rest}) _takeQueued(
    MemeState meme,
    String player,
    Set<String> taken,
  ) {
    final queue = meme.upcoming[player];
    if (!meme.streamed || queue == null || queue.isEmpty) {
      return (pick: null, rest: const []);
    }
    final first = queue.first;
    if (taken.contains(first) || !meme.templates.containsKey(first)) {
      return (pick: null, rest: const []);
    }
    return (pick: first, rest: queue.sublist(1));
  }

  /// The next reroll candidate of [player] from its queue, or `null`; also
  /// returns the queue left, topped up when it runs short.
  ({String? pick, List<String> rest}) _nextCandidate(
    MemeState meme,
    String player, {
    required String current,
    required Set<String> taken,
    required Map<String, int> shownToPlayer,
    required Map<String, int> shownTotal,
  }) {
    if (!meme.streamed) return (pick: null, rest: const []);
    final queue = [...?meme.rerollQueue[player]];
    String? pick;
    while (queue.isNotEmpty && pick == null) {
      final next = queue.removeAt(0);
      if (next != current &&
          !taken.contains(next) &&
          meme.templates.containsKey(next)) {
        pick = next;
      }
    }
    final rerollsLeft =
        meme.rerolls - (meme.rerollsUsed[player] ?? 0) - (pick == null ? 0 : 1);
    if (queue.length < MemeState.prefetchAhead && rerollsLeft > queue.length) {
      final seen = {...shownToPlayer};
      if (pick != null) seen[pick] = (seen[pick] ?? 0) + 1;
      queue.addAll(
        _drawMemeQueue(
          meme,
          shownToPlayer: seen,
          shownTotal: shownTotal,
          avoid: taken,
          after: [current, ?pick, ...queue],
          current: pick ?? current,
          count: math.min(rerollsLeft - queue.length, _candidatesAtOnce),
        ),
      );
    }
    return (pick: pick, rest: queue);
  }
}
