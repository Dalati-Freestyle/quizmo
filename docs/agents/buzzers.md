# Buzzers and clocks

What keeps buzzers and times fair: the clock of every device, measuring it against the host, and who gets the floor. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Clocks (#233)

* Everything that measures or orders during a game uses `steadyNowMicros` / `steadyNow` (`core/sync/clock.dart`): aligned
  with the system clock once, then a `Stopwatch`. `systemNowMicros` and `DateTime.now` are only for dates people read or
  files keep. All parties of one process share that clock; never mix the two in one comparison.
* It may stand still while a device sleeps. `QuizClient` compares it with the system clock (`_noticeSleep`), and what the
  player does then waits for a fresh probe (`_whenSynced`): every message with a client timestamp goes through it.
* `ClockSyncEstimator` forgets all older probes when a new one contradicts them: also a host that slept is noticed.
* A restored game moves the clock to its last saved moment first (`steadyAtLeast`), so nothing recorded lies in the future.
