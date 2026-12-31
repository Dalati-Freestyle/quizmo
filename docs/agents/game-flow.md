# Course of a game

What happens between the start and the end of a game: answers of a team, drafts, grading, slides, autopilot, warm-up, awards, self-paced mode. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Team answers

* In a team game every team gives **one** answer (`GameState.sharesTeamAnswers`): the last one by calculated host
  timestamp, whoever sent it. Biggest Snowflake (compared per player) and buzzer rounds are excluded. `RoundState.answers`
  holds at most that one answer per team, earlier ones are in `replacedAnswers` (host only); `_withValidTeamAnswers` in
  the engine restores this after every change (also team changes and removals). A judged answer is final.
* When every team answered, `RoundState.answerDeadlineMicros` starts a countdown (`answerCountdown`) before the answers
  close; replacing restarts it. This holds for every question kind, also with a soft time limit: host graded rounds
  then go to grading, all others are revealed. Who must answer is `GameState.expectedAnswerers` (one entry per team).
* Guest snapshots withhold all answers in every format until the reveal. What one player may see (own and team answers)
  travels as `PlayerAnswers` per connection (`GameSnapshotMessage.answers`), in the preview through
  `PlayerSessionCubit.local(answers:)`.

## Drafts

* Input that is not sent yet (`AnswerDraft`) is reported by the players (`DraftMessage`, at most every 300 ms) and kept
  by the engine outside `GameState`, only the last one per player. When the answers close (expiry, end or reveal by the
  host) the engine locks the round, waits `draftGrace` for drafts under way (after a time limit see
  [buzzers.md](buzzers.md#time-limit-235)) and counts the last draft of every team (or
  player) without a sent answer, ordered and bounded by host timestamps, never by arrival
  (`RoundState.adoptedPlayerIds`, no time bonus). Every new question kind states `supportsDrafts` / `acceptsDraft`.
* Team mates see each other's drafts live (`TeamInputsView`): the hub sends `TeamDraftsMessage` (bundled, long text cut
  off) only to connected members of the same team while that team may answer, and `PlayerAnswers.drafts` with each
  snapshot. Never put drafts into `GameState`, the server log or anything other teams or TVs receive.

## After the end

* After `FinishQuizEvent` guests and TV keep the final standings, so no question starts any more: the host's buttons ask
  `QuizEngineState.canStartQuestion`, and the engine refuses. Teams and order may still change (`canStartRound`).

## Grading by the host

* Answers the host judges (manual free text, verbal rounds) are graded together in `GradingDialog`. `GradingHost` opens it
  once per round when the answers are closed (`RoundStatus.locked`), shared by dashboard and preview. The choices stay in
  the host's UI until `ConfirmGradesEvent` books all verdicts and reveals (or opens the steal round) in one state.
  Verdicts never reach guests before the reveal.

## Interstitial slides

* `Quiz.slides` (`InfoSlide`, schema 12): unscored screens with title, text and media, placed before a
  question (`beforeQuestionId`, `null` = at the end). They are not questions and never enter the question
  bank, scoring, reports or format rules.
* `GameState.slides` is host-only (stripped like the question bank); `GameState.activeSlide` is public
  (`forWire`) and its media are served like question media. `ShowSlideEvent` works only between questions,
  starting a question hides the slide. TV and player render `InfoSlideView` while `GameState.showsSlide`.
* Category slides (schema 19): `InfoSlide.category` ties a slide to the questions of that category (`sameCategory`,
  one slide per category, `categorySlideOf`). Categories are picked in the editor with `CategoryField` (existing ones
  from `Quiz.categories`, or a new one); `Quiz.hasPartialCategorySlides` drives the warning in editor and host.
  The host setting `GameState.categorySlides` ("Kategorie-Folie vor jeder Frage", `SetCategorySlidesEvent`, not part
  of the quiz) makes `StartRoundEvent` show the category slide first and start the question on the next start; a
  question without slide starts as before. In Pokerchips it starts the category phase instead with
  `PokerState.stakesBeforeReveal`: teams bet on the category (`PokerState.acceptsStakes`, wagers addressed by
  `roundStartedAt`), and closing the betting (`OpenPokerAnswersEvent`) reveals the question. Jeopardy boards ignore it.
  During a category phase `activeSlide` is the category slide, `showsSlide` is false, and guests may not fetch the
  hidden question's media (`visibleGuestMedia`). Every category phase (also the one of `beforeReveal` jokers) shows
  the text and media of the category slide: `PokerCategoryView` on players, `TvCategoryStage` on the TV.

## Autopilot (#103)

* `Autopilot` (`core/engine/autopilot.dart`, owned by the engine as `engine.autopilot`) only adds ordinary engine
  events; `nextAutopilotStep(game, now)` is the pure rule. A phase with a clear end ends with its time limit or, without
  one, once every connected participant is done (`autopilotWaitsFor`, #225: answers, stakes, votes of creative tasks,
  memes; disconnected players are waited for until the host kicks them, in the engine too (`expectedAnswerers`,
  `_memeWaitingFor`; a kick closes what only waited for them), eliminated ones only practise). Only phases without an end have a pause
  (`AutopilotSettings`: before a question and on slides, solution); never add a guessed answer time again. It uses the engine's clock and
  timers, so the preview simulates it. Questions a host must judge (`requiresManualGrading`, buzzer
  `answeredByEveryone == false`, verbal mode) are skipped (`autopilotPlays`); when only those are left the quiz
  finishes early. Jeopardy cells are taken row by row through `SelectJeopardyCellEvent`, Daily Doubles wager the row.
  A player's pick is confirmed (declined when only a host can play the question; the host's dialog closes by itself),
  answers on a board are closed with `RevealRoundEvent` so the others can steal, and slides at the end are shown before
  it finishes. A running pause never starts over because of an unrelated change of the state.
* The switch and the pauses are in the live round section (`AutopilotPanel`), shared by dashboard and preview.
  Self-paced play without a running host is the self-paced mode (#113) below.

## Self-paced mode (#113)

* The owner publishes a quiz with a deadline from the library ("Im Selbstlernmodus veröffentlichen",
  `SelfPacedPublishDialog`); `SelfPacedClient.publish` uploads it in pieces over `selfpaced/publish` (only from the
  server's own origin: browsers send it, apps set it through `connectWithOrigin`). The relay keeps the run
  (`SelfPacedHost`, `core/selfpaced/self_paced.dart`) and saves it to `QUIZMO_DATA_DIR` (`/data`, volume
  `quizmo_data`); the host needs not stay online.
* Players open `?view=selfpaced&run=<id>` (`SelfPacedPage`, deferred), join with a name and a device key
  (one participation per device and name) and get the questions one by one. Only questions that resolve without a
  host are played (`Question.resolvesItself`); the clock runs on the relay (`selfPacedGrace`), late answers count
  as missed, solutions and later media stay on the relay (`SelfPacedRun.mayLoad`) until the deadline.
* After the deadline everybody sees leaderboard and solutions (`SelfPacedResultsView`); before it only the owner
  key gets the progress (no answers). Owner keys stay on the publishing device (`SelfPacedStore`).

## Warm-up (#174)

* `GameState.warmup` (`WarmupState`, `engine_warmup.dart`): a reaction game in the lobby, started by the host in the start
  section, cleared by `_publish` as soon as the quiz starts. The moment of the signal is sent ahead and shown by every
  device's host clock (`WarmupPhaseBuilder`), so no connection is at an advantage; presses are timed on the device
  (`WarmupPressMessage`), never by arrival. A press before the signal or within 100 ms is a false start, one without a
  synchronised clock has no time. Nothing of it reaches report, scores or lobby totals.

## Awards (#165)

* `quizAwards` (`core/data/quiz_awards.dart`) finds at most five `Award`s (sealed, `core/models/award.dart`) in a game of
  at least three questions, in a fixed order; they travel in `GameProtocol.awards`, so only after the end. Every award
  asks the data, never a format or question kind; a new kind that knows "how close" overrides `Question.precisionOf`. A
  Meme-Party has `memeAward` from its public results (a buddy counts as `MemeScoring.buddyLikes` likes); a finale with a
  winner decides it (`MemeFinaleAward`). Ties name everybody; what everybody has is no award.
* Words and icons are exhaustive in `common/awards_view.dart` (`awardText`, `AwardsList` for players and report,
  `TvAwardsStage` before the standings of `TvFinalStage`). Host setting `GameState.showAwards`.

## Progress chart

* `GameProtocol.progress` (`ProgressSeries`, built in `game_protocol_builder.dart` from `SessionReport.progress`, final
  value incl. corrections) feeds `ScoreProgressChart` on the player final page, the host report (dashboard and
  preview), the TV end stage (alternating with the solution overview, no slider) and `protocolChart` in the PDF (range
  chosen on the final page). Window, gaps, axis and tooltip values are pure Dart (`core/models/score_chart.dart`).
