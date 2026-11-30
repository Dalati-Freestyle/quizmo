/// What the standings show next to a poker team's chips (#82).
library;

import 'game_state.dart';
import 'round.dart';

/// The stake of one team for the question on stage, as far as the snapshot
/// at hand may tell. Guests receive redacted snapshots (#81), so a foreign
/// stake shows only as [StakeHidden].
sealed class TeamStake {
  const TeamStake();

  /// The stake of [teamId] in [game] (host state or guest snapshot).
  static TeamStake of(GameState game, String teamId) {
    final poker = game.poker;
    if (poker == null) return const StakeNone();
    final onStage = poker.betting || game.round.question != null;
    if (!onStage || game.round.status == RoundStatus.idle) {
      return const StakeNone();
    }
    final wager = poker.wagers[teamId];
    if (game.round.status == RoundStatus.revealed && (wager ?? 0) > 0) {
      final before = poker.roundStartChips[teamId];
      return StakeResult(
        wager!,
        before == null ? null : poker.ownedBy(teamId) - before,
      );
    }
    if (wager != null) {
      return wager == 0 ? const StakeSittingOut() : StakeAmount(wager);
    }
    if (poker.placedTeamIds.contains(teamId)) return const StakeHidden();
    // Bankrupt teams answer for practice only, without a stake.
    if (poker.availableFor(teamId) == 0) return const StakePractice();
    return poker.betting ? const StakePending() : const StakeSittingOut();
  }
}

/// No poker question on stage.
final class StakeNone extends TeamStake {
  const StakeNone();
}

/// The team has not placed its stake yet.
final class StakePending extends TeamStake {
  const StakePending();
}

/// The team placed a stake this viewer may not see (yet).
final class StakeHidden extends TeamStake {
  const StakeHidden();
}

/// The team sits this question out (stake 0, or no stake once betting closed).
final class StakeSittingOut extends TeamStake {
  const StakeSittingOut();
}

/// A bankrupt team that only answers for practice.
final class StakePractice extends TeamStake {
  const StakePractice();
}

/// A visible stake of the open question.
final class StakeAmount extends TeamStake {
  const StakeAmount(this.amount);
  final int amount;
}

/// The stake of a resolved question and the net change of the team's chips
/// in it (`null` when unknown, e.g. saves of older versions).
final class StakeResult extends TeamStake {
  const StakeResult(this.amount, this.change);
  final int amount;
  final int? change;
}
