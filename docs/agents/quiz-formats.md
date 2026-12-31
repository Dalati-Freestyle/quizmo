# Quiz formats, scoring and jokers

How a question bank is presented and played: Jeopardy, Pokerchips, Knock-out, Biggest Snowflake, scoring rules, jokers. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Adding a New Quiz Format

1. Add a case to the sealed `QuizFormat` (plus its `fromJson` tag) and increase the quiz `schemaVersion`. A file without a `format` entry stays a standard quiz when imported by the corresponding older-schema importer.
2. Put its static layout/rules in a pure Dart model and its live bookkeeping in a nullable field of `GameState` (see `JeopardyState`). Strip everything secret in its `redacted()` (e.g. Daily Double positions); `GameState.redactedForPlayers` must call it.
3. Drive it through new `QuizEngineEvent`s in `QuizEngineBloc`; cover the rules with tests under `test/core/engine/` before wiring UI.
4. Validate it in `Quiz.validationErrors()` (the sealed `switch` forces you to).
5. Add the host panel, the TV stage and the player view; TV and player screens render from the redacted snapshot only.

## Adding Scoring Rules / Team Modes

* Implement rules inside `lib/core/engine/scoring_rules.dart`.
* What a wrong answer costs (`WrongPenalty`, sealed, schema 32: fixed, share of the question, share of the own total) is
  set per quiz: `QuizFormat.wrongPenalty` (standard, knock-out; copied into `GameState.wrongPenalty`) or
  `JeopardyBoard.wrongPenalty`, which only counts with `penalizeWrongAnswers`. `null` leaves it to the question's rule or
  the row. Every place that scores goes through `evaluateSubmission` / `evaluateAccuracy` with the penalty and
  `GameState.competingScoreOf`; `_penaltyFor` is the engine's one decision (never on a Daily Double).
* Always write unit tests under `test/core/engine/` for any new scoring rule or team aggregation logic before connecting it to UI components.

## Jeopardy format

* Board = categories (columns) × rows; `rowPoints` gives the points per row, categories may hold different numbers of cells (missing cells are empty). Rules per quiz: `penalizeWrongAnswers`, `allowSteal`; optional Daily Double flag per cell.
* The quizmaster clicks the cell the picking team asked for (`SelectJeopardyCellEvent`); the pick rotates through the teams after every question (`SetJeopardyTurnEvent` overrides it). A Daily Double first waits for `PlaceDailyDoubleWagerEvent`; the wager is capped by `QuizEngineBloc.maxDailyDoubleWager`, a miss always costs the wager and a Daily Double can never be stolen.
* The picking team answers first; with `allowSteal` a miss (or an unanswered question) restarts the question for the *other* teams (`JeopardyState.isStealRound`). The last answer of a team counts (see [Team answers](game-flow.md#team-answers)).
* `JeopardyBoard.answerers` (schema 32): `pickingTeam`, `buzzerForAll` (everybody in buzzer questions) or `everybody` (in
  every question). A question opened that way, never a Daily Double, starts with `RoundState.buzzerOpenForAll`, the same
  flag as when the host reopens the buzzer for everybody (despite its name also for other kinds): nobody is asked first
  and there is no steal round. The pick still rotates. The host may change it in the running game
  (`SetBoardAnswerersEvent`, `JeopardyState.answerersOverride`, from the next question on, kept by a reset); the engine
  asks `JeopardyState.answerers`, never the board's. Ask `GameState.mayAnswerQuestion`, never `JeopardyState.mayAnswer`
  alone.
* `StartRoundEvent` / `NextQuestionEvent` are routed through the board in a Jeopardy session; do not bypass it.

## Pokerchips format

* `PokerFormat` stores configurable starting chips per team. Each question starts with a betting phase; the host explicitly closes betting before answers and resets the answer clock then.
* Stakes are reserved per team and may be changed until the host closes betting; replacing a stake refunds the previous reservation. A fully correct answer pays twice the stake; a wrong or absent answer loses the stake. Partial correctness has no payout. Zero stake skips scoring; teams that still have chips skip answering, but bankrupt teams may continue answering for practice without earning points or chips. This practice-only status must stay visible. Chip balances never become negative.
* Quiz templates may have no predefined teams. Teams created during joining receive the configured starting chips.
* Since quiz schema 12 `PokerFormat` has an optional `minStake` (default 0 = sitting out allowed) and `maxStake` (`null` = no limit), copied into `PokerState`. `PokerState.allowsStake` is the only range check (engine and player view); a team with fewer chips than `minStake` must go all-in. Closing the betting raises every lower or missing stake of a team with chips to the minimum.
* `PokerState.eliminations` records when a team went out (number of the played question, 0 = unknown in old saves).
  It is set after a settled question (`_reveal`) or a chip correction between questions, never by an all-in, and is
  restored when the correction that brought the team back is undone. Every ranking (host, players, TV, protocol,
  report) comes from `rankTeams` / `rankPlayers` in `lib/core/models/standings.dart`; never sort teams elsewhere.
* Stakes of other teams are hidden from guests (#81): `PokerState.stakeVisibility` (`hostOnly` default, `afterClose`,
  `always`; host setting `SetStakeVisibilityEvent`, not part of the quiz) and `stakesRevealed` (`RevealStakesEvent`,
  per question) decide. Redaction happens on the server: `GameState.pokerForGuests` / `PokerState.forGuests` drop
  foreign `wagers`, show foreign `chips` as available chips (balance + reserved stake) and list `placedTeamIds`; use
  `PokerState.hasPlaced`, never `wagers.containsKey`, for "has bet". Each player connection (and each preview player,
  `PreviewSession.guestSnapshotsFor`) gets `GameState.personalizedFor` its team; TVs get the public view. Resolved
  questions make their stakes public.
* Standings (player `ScoreboardView`, host, TV `TvStanding.stake`) show each team's stake from `TeamStake.of` (sealed:
  pending, hidden, sitting out, practice, amount, result with the net change from `PokerState.roundStartChips`), always
  from the snapshot at hand, so hidden stakes stay hidden. Rankings still follow the chips only.
* All question kinds use the same team chip accounting. A team is settled exactly once per question, with its valid answer (see [Team answers](game-flow.md#team-answers)); buzzer teams are settled individually. Reset restores starting chips. Players and TV use redacted snapshots, and unrevealed poker answers must not be broadcast.

## Knock-out format (#102, schema 21)

* `KnockoutFormat(lives)`; live state `GameState.knockout` (`KnockoutState`, `core/models/knockout.dart`), keyed by
  participant id (team in team games, player otherwise), public in guest snapshots. Engine rules in
  `engine_knockout.dart`: settled once per round at the reveal (`settledRounds`). A participant keeps its lives with
  any accuracy above 0 or a correct buzzer attempt; when `Question.answeredByEveryone` is false (buzzer) only wrong
  attempts cost a life. If every remaining participant would go out at once, nobody does (`suddenDeaths`).
* Host corrections `AdjustLivesEvent` (only while no answers are open) bring a participant back. Rankings come from
  `compareKnockout` inside `rankTeams` / `rankPlayers`; `GameState.eliminatedAt` feeds every "Ausgeschieden" label
  (poker and knock-out). Host section `DashboardSection.extras` ("Joker und Leben": `HostKnockoutControls` + `HostJokerControls`), status lines
  `knockout_texts.dart` for host, players and TV. Always reveals after each question; no poker jokers, no
  double points.

## Biggest Snowflake format

* `SnowflakeFormat` (quiz schema 10) stores **no solutions**: the rarest answer of a round wins. `scoring` is `winnerOnly` (only the rarest answer scores) or `graded` (the share falls linearly with every step of more common answers; the most common one earns nothing). The shares come from `snowflakeShares` in `scoring_rules.dart`: equally rare answers share a step, and when at least two participants answer and all agree nobody scores.
* Only kinds with a finite, deterministic answer set can be played. A kind opts in through `Question.supportsUniqueness` / `Question.uniquenessKey` (multiple choice, true/false, ordering, matching); format code never names concrete kinds. A new kind with such an answer set overrides both.
* Questions of a snowflake quiz have no solution: `Quiz.validationErrors()` rejects stored solutions and unsupported kinds, the importer and the editor strip solutions with `Question.withoutSolution()`, and a solution-less question is only valid in this format (`structureErrors` vs. `solutionErrors`).
* The points are the question's own `ScoringRule` multiplied by the share. Answers are compared per player, also in team mode.
* `GameState.snowflake` carries the rule; every `RoundState` of the session is stamped with it, and `RoundState.accuracyFor` / `snowflakeGroups` derive shares from the submitted answers. Guest snapshots withhold all answers until the reveal (`hiddenAnswerCount` keeps the count), so nobody can copy the minority. Views show `SnowflakeResultView` instead of a solution.

## Jokers

* A quiz has jokers only when they are configured at creation (`Quiz.jokers`, schema 12); an empty list means
  none. `Joker` is a sealed hierarchy in `lib/core/models/joker.dart`; every kind states the formats it can be
  played in (`Joker.isSupportedBy`), `Quiz.validationErrors()` rejects the others and the editor only offers
  supported kinds (`kJokerTemplates` in `joker_texts.dart`). Format code never names concrete joker kinds.
* Live bookkeeping is `GameState.jokers` (`JokerState`: uses per team, plays of the question on stage). It is
  public in guest snapshots. A team takes part in one joker per question at most (as player or target).
* Players play jokers with `UseJokerMessage` → `UseJokerEvent`; the host may play or take back
  (`RevokeJokerEvent`) on behalf of a team. A cancelled question returns its jokers and their price.
* Poker jokers (played while betting): `CreditJoker` ("Kredit", a miss only costs `maxLoss`) and
  `ForcedStakeJoker` ("Zwangseinsatz": forces `stake` on another team, locked; a miss costs `lossFactor` × the
  stake; the attacker pays `cost`). Settlement goes through `pokerSettlement` in `scoring_rules.dart`.
* Standard/Jeopardy jokers (schema 20, #95, `playedWhileAnswering`): `DoublePointsJoker` ("Doppelte Punkte",
  `applyJoker` in `scoring_rules.dart`, penalties only with `doublePenalty`) and `ReduceOptionsJoker`
  ("Antworten reduzieren"). Both are played by a team while the answers are open and before it answered, never on a
  Daily Double; `GameState.answeringJokerProblem` is the one rule (engine, host and player buttons). Which options
  disappear is the question's business (`Question.reducible` / `reducibleOptionIds` / `withoutOptions`); the hidden
  ids travel in `JokerPlay.hiddenOptionIds` and only to the playing team (`JokerState.forGuests`, `personalizedFor`).
  `ExtraTimeJoker` (schema 25) extends the answer time of the playing team only: the round's timer runs to the
  longest extra time (`GameState.roundExtraTime`, not the picking team's in a steal round), every other team is refused at its own limit (`_rejectSubmission`,
  drafts, `remainingAnswerTime(teamId:)`). `AudienceJoker` (schema 25) stores the anonymous distribution of the other
  teams' answers so far in `JokerPlay.audience`, only for the playing team (like hidden options).
  The host plays and takes them back in `DashboardSection.extras` (`HostJokerControls`, shared with the poker section).
* Category phase: with a joker that has `beforeReveal`, every poker question starts with
  `PokerState.questionHidden` (guest snapshots carry no question, only `PokerState.category`). Order:
  category → `beforeReveal` jokers → `RevealPokerQuestionEvent` → other jokers and stakes → answers. Player
  (`PokerCategoryView`) and TV (`TvCategoryStage`) show this phase separately. Players address the round by
  `roundStartedAt`, never by a question id they cannot know yet.
