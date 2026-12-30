# Buzzers and clocks

What keeps buzzers and times fair: the clock of every device, measuring it against the host, and who gets the floor. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Clocks (#233)

* Everything that measures or orders during a game uses `steadyNowMicros` / `steadyNow` (`core/sync/clock.dart`): aligned
  with the system clock once, then a `Stopwatch`. `systemNowMicros` and `DateTime.now` are only for dates people read or
  files keep. All parties of one process share that clock; never mix the two in one comparison.
* It may stand still while a device sleeps. `QuizClient` compares it with the system clock (`_noticeSleep`), and what the
  player does then waits for a fresh probe (`_whenSynced`): every message with a client timestamp goes through it.
* The clock is measured in series of `QuizClient.probesPerSeries`, one after the other, every 10 seconds (#232): the first
  answer often finds the radio of a phone asleep. The estimator keeps 80 seconds and trusts the fastest probe. The host
  gets one `ClockReport` per series, `_onTimeSync` drops tiny changes, and the room never hears of a measurement. The
  player page does not rebuild for one either (`PlayerSessionState.onlyClockMoved`), except while a buzzer is about to
  open or the reaction game runs: those time themselves by that clock while they are built.
* `jitterMicros` only looks at the three fastest probes; beyond `unsureAboveMicros` the host sees „Uhrenabgleich
  unsicher“ at that device (`Player.clockUnsure`).
* `ClockSyncEstimator` forgets all older probes when a new one contradicts them: also a host that slept is noticed.
* A restored game moves the clock to its last saved moment first (`steadyAtLeast`), so nothing recorded lies in the future.

* With the screen reader support on, Flutter Web holds a touch on a button back until the finger lifts (at most 200 ms).
  `touch_age_web.dart` notes the DOM event itself, and `PlayerSessionCubit` takes that age off the time of every press
  (question, duel, warm-up). A new kind of press must do the same.

## Shared release (#231)

* A buzzer opens for everybody at one instant of the host clock. `_withBuzzerRelease` (`engine_release.dart`, called by
  `_publish`) notices that a buzzer opens, whatever opened it (question, end of the bets, reopening, restored game), so no
  format or handler needs its own code: it only sets `acceptingAnswers`.
* `RoundState.release` first waits (`isWaiting`) for `BuzzerReadyMessage` of every device in `readyReporters` that is
  connected and may press: `QuizClient._prepareBuzzer` measures one probe series, then reports. The host waits at most
  `buzzerReadyTimeout` (3 s) and names the silent ones (`missingPlayerIds`, host only). Devices that do not announce
  `reportsReady` when joining count as ready. Then the host sends `opensAtMicros`, `buzzerLead` (1.5 s) ahead.
* Time limit, speed points and reaction times count from the release: `timerStartedAtHostMicros` is `null` while devices
  are awaited, and `elapsedAt` follows it. Ask `RoundState.buzzerHeldAt` whether a press is too early; device, hub and
  engine refuse it, and nobody is locked out for it.
* Views use `BuzzerHoldBuilder` (`common/buzzer_hold.dart`), which rebuilds at that instant („Gleich geht's los“).
  „Du bist dran!“ waits for it too (`pendingTurn(held:)`), and the TV shows the full time until then.

## Duel between simultaneous presses (#234)

* Presses less than `duelWithin` (1 ms, what browsers can tell apart) after the first one are simultaneous; arrival never
  decides. `_onLockBuzzer` then starts a `BuzzerDuel` (`engine_duel.dart`) instead of giving the floor; members of one team
  need none. The floor itself is only given in `_giveFloor`.
* A duel is a round of the reaction game: `BuzzerDuel.signal` is a `WarmupState`, so its rules (signal sent ahead, false
  start, press on the host clock) stand only there. The round is `locked` without an active player meanwhile, so its time
  stands still and other buzzers are closed; autopilot and reopening wait.
* `_withDuel` (from `_publish`) derives the only timer from the state: last press, one second after the first one, or the
  end of the signal. So a lost connection, a removed player or a restored game (new signal) needs no code elsewhere.
* No valid press or the same time again: another duel, `BuzzerDuel.maxRounds` in all, then the lot. The order of the result
  replaces the order of the presses (`_comparePresses`); points still follow the press on the question.
* The player's normal buzzer answers the signal (`PlayerSessionCubit.buzz`); everything else is `DuelPanel`, the same for
  phones, TV and host.

## Time limit (#235)

* The moment of the press on the host clock decides, for buzzers and every sent answer (`_rejectSubmission`), never the
  arrival. `_ownEnd` is the one place that knows when a player's time is up (extra time joker, soft limits).
* After the limit the engine locks the round and waits `expiryGrace` for what is under way (`_waitsForLate`, the same
  `_DraftWait` as for drafts, so there is only one wait). `RoundState.checkingLate` is public: TV, phones and host say
  „Zeit abgelaufen, letzte Antworten werden geprüft“, nothing is revealed, and the autopilot does nothing. `_publish`
  sets the flag; never set it elsewhere.
* A first press starts its own wait (`buzzerGraceWindow`), which the end of the time never cuts off. Nobody left who could
  still answer: no wait.
* Devices lock their input by themselves at their own end (`PlayerSessionCubit.timeIsUp`).

## Adjustable waits (#236)

* The four waits (`BuzzerWait` in `core/models/buzzer_timing.dart`: after the first press, lead, ready, after the time
  limit) are settings of the host device (`BuzzerTimingStore`), never of a quiz, so they need no `schemaVersion`.
  `hostEngineFor` and `PreviewSession` read them when a game is created; numbers beyond the limits are clamped.
* The engine's own defaults for lead, duel and the wait after the time limit are zero, for tests; a new wait needs a
  `BuzzerWait`, a label, a help text and both call sites.
