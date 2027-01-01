# Technical logs of all devices

What the devices note, how the host collects it, and the export (#227). Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

* **Writing:** every device keeps `DiagnosticLog.device` (`core/diagnostics/`), always and in memory only. Entries are
  fixed English texts with numbers. **Never** write names, answers, question texts, chat, codes, keys, tokens, links,
  addresses or quiz ids into one, nor an engine `notice` (it names players). An error goes through `addError`
  (`describeError` drops the input that caused it), a medium or sound that fails through `logMediaProblem`.
  Leaving on purpose is no warning (#257): `QuizClient._drop` gives up its socket before it closes it.
  `scrubDiagnostic` / `scrubStack` are the net below that, not a reason to rely on it; the host runs them again over
  everything it receives. `test/backend/diagnostics_collect_test.dart` searches a whole export for secrets: extend it
  with every new kind of entry.
* **Limits:** `DiagnosticBuffer` (count and size; warnings and errors have a place of their own),
  `DiagnosticsCollector.maxTotalSize` per lobby, `DiagnosticsPull.maxPieces` per request. Nothing that repeats with every
  frame, snapshot or press may write an entry; note changes only (`_logPhase`, `_logClock`).
* **Travelling:** a device names its log when it joins (`diagnosticLog`; without it the overview says "older version").
  `DiagnosticsMessage` tells it whether the host collects and asks for the entries after a number; one
  `DiagnosticsChunkMessage` answers it. Pieces nobody asked for are ignored. The host asks at the end of a game, on its
  export button and after a reconnect, `atOnce` devices at a time, and never while `diagnosticsMayTravel` says that
  somebody can answer, buzz or write: a new phase with input belongs into that function.
* **Session:** `beginSession` marks where a room starts. Entries of an earlier room never go to another host.
* **Time:** entries stay on the clock of the device and are converted with the offset of their moment when they are sent;
  the export knows only the host clock.
* **Host:** `HostServerCubit.diagnostics` lives as long as the lobby. The switch (`CollectDiagnosticsSettings`, on by
  default) is in the settings ("Fehlersuche") and, with the export, in `DiagnosticsControls`: in the server log section
  (hidden in a fresh dashboard layout) and in the final report; without a
  `HostServerCubit` (the preview) they show nothing. `HostLogJournal` keeps the logs next to the saved game, for the last
  game only: the host's own (`diagnostics.json`) and those of the devices (`diagnostics-devices.json`, #255, at most
  `maxStoredDeviceLogs`, deleted with the saved game, without names: the saved game knows them). Both carry the
  `recoverySessionId` and are ignored by any other game. "Before the restart" is only what another run of the app wrote
  (`StoredHostLog.before`, `DiagnosticLog.id`, #256); opening a game again does not make one. A player of the saved game
  without a log is named in the overview. Players read in the lobby and at the end that the host gets the log (`DiagnosticsNotice`).
* **Export:** `diagnostics_export.dart` writes a ZIP: `overview.txt` (every device, also the ones whose log is missing and
  why), `timeline.txt` and one file per device. Players are numbers unless the host asks for their names. The export of
  one device (Settings → "Fehlersuche") is part of the web player: `device_diagnostics_tile.dart` imports nothing of the host.
