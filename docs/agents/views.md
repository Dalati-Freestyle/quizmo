# Host, player and TV views

The web player bundle, the parity of preview and real game, the TV, the admin sections and the ways to the main menu. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Preview and real game must behave the same

The quiz preview (editor → "Preview quiz") and the hosted game must show the same views. Differences between
preview and real player/TV devices have been reported repeatedly, so every change to the host, player or TV
views MUST be checked in both, and the views are shared structurally:

1. **Host:** the game controls exist only in `buildGameSections` (`lib/presentation/quizmaster/game_sections.dart`)
   plus `JeopardyPickConfirmation` and `GameModeMenu`. `HostDashboardPage` adds only host-only sections (server,
   session access, guest Wi-Fi, recovery, server log); the preview adds only its simulation controls. Never build
   game panels (`LiveRoundPanel`, `QuestionBankPanel`, …) directly in either screen.
2. **Player:** joined players see `PlayerGameColumn` (status, player list `PlayerRoster` #142, device test, game, final
   page with protocol; the player page moves the list's toggle into its app bar, `inlineRosterToggle: false`) inside
   `SessionNotifications`, both in `PlayerPage` and in the preview's `LocalPlayerBoard`.
3. **TV:** both render `TvScreen` from the redacted guest snapshot (`guestSnapshotOf`).
   The optional admin section "TV-Vorschau" (`TvPreviewPanel`, also in the preview) renders the same `TvScreen` through
   `TvCanvas` from the guest snapshot, as a still picture (`StillMedia`: no players, no sound, no input), never as
   a watching connection.
4. `test/presentation/preview_parity_test.dart` guards this; extend it when adding views or sections.
5. A host started with `flutter run` embeds whatever `assets/web_client/bundle.zip` is on disk. If it is stale,
   browser players and TVs miss new features although host and preview have them. The dashboard shows a red
   `OutdatedWebClientBanner` and the tech check fails ("Web-Player"); rebuild the bundle with
   `dart run tool/bundle_web_client.dart` before testing a host on real devices.

## What the TV tells, on the player's device (#144)

* `PlayerRoundOverview` (`presentation/player/round_overview.dart`) is the last thing in the player's question view, for
  guests without a TV in sight: how many answered while the question is open (not in buzzer or verbal rounds, not during a
  vote), after the reveal the points of this question, everybody's answers and the short standings
  (`ScoreboardView.compact`: the own row always stays). Wide windows have the standings beside the question instead.
  It is left out next to an own TV view (below).
* It renders the guest snapshot only and stays below every control, so nothing it shows moves an answer under a finger.
  After the reveal it waits for the drumroll like the solution. Kinds that show everybody's answers in a result view of
  their own are left out in its exhaustive switch; a new kind has to decide there.
* TV and phone take the points of a question from `ScoreState.pointsByPlayer`.

## The TV view of a player at a computer

For rounds where everybody sits at an own screen, `PlayerGameColumn` shows the TV view and the controls side by side.

* **When:** `stageFits` (room for both: a laptop, never a phone) and `StageSettings` (per device; without a choice on at
  Windows, macOS and Linux, also in a browser there). `StageToggleButton` switches it, in the app bar or, in the preview,
  above the game. Below that size and with the view hidden the page is the one of a phone.
* **Stage:** `PlayerStage` renders `TvStageView` (`tv_page.dart`), the same widgets as the TV, from the guest snapshot of
  this player. Never build a second version of a TV view for it: a new view or format appears there by itself.
* **Marker:** `StageBeside.of(context)` tells both sides that they stand next to each other. The controls then leave out
  what the stage shows (question, media, solution, slide, overview), and the stage leaves out what only a room needs (join
  codes, "on the phone") and the options before the reveal, which are in the controls. Whoever adds something to one side
  checks that it is on the page exactly once.
* **Answers that need room** (`_answeredOnPicture`: map, picture, creative task, and the caption of a Meme-Party) take the
  large side until the reveal. A new question kind has to decide there.
* `StagedLayout` gives both sides the `MediaQuery` size of their part, so the views lay themselves out like on a phone of
  that width. The controls keep their `GlobalKey`: a half typed answer survives switching the view.
* Tests: `test/presentation/player/player_stage_test.dart`.

## Changing the Web Player

The embedded host serves the Flutter Web player itself, so a guest only needs
the LAN address — no install, no second web server.

1. The build is packed into `assets/web_client/bundle.zip` by
   `dart run tool/bundle_web_client.dart`; the release pipeline rebuilds it.
2. When explicitly building a host locally, rebuild this bundle first so the
   updated archive is embedded. No local build is required after an agent session.
3. The zip is a build artifact (git-ignored). A missing archive must never break
   the host: it degrades to a placeholder page plus a warning in the server log.
4. **Never** list the nested Flutter Web output directories in `pubspec.yaml`.
   `pubspec.yaml` only bundles files directly inside a declared asset folder, so
   the single zip is what keeps that list from rotting.
5. Release bundles are **WebAssembly with the JavaScript build as fallback** (`flutter build web --wasm`, #120;
   `--no-wasm` and `--debug` build JavaScript only). Browsers without WasmGC load JavaScript by themselves. Keep
   every package and every web interop Wasm-compatible (`dart:js_interop`/`package:web`, never `dart:html` or
   `dart:js`), choose browser code with `if (dart.library.js_interop)` (`dart.library.html` is false in WebAssembly and
   silently picks the stub, `test/core/conditional_imports_test.dart`), and keep the MIME types of `.wasm` and `.mjs` (`mimeTypeFor`). dart2wasm does not split deferred
   imports: they still defer work, but their code is in the main module. Frame and load measurements:
   `tool/bench/frames/`, `docs/performance.md` section 3.

6. Flutter names its files the same in every version, so the host answers with an `ETag` and `no-cache`: the browser asks
   every time and gets a 304 (`static_handlers.dart`). Only `flutter-canvaskit/<version>/` may be kept without asking.
   A `DescribedWebClientBundle` knows the tag without reading the file, and the packed player goes out as it lies in the
   ZIP (gzip, never compressed on the fly, #216). Renderer and default font come from the host, never from a CDN.

## Start of the app

`_SessionHome` (`app.dart`) goes back into the last game only when this device was still playing it
(`SavedSessionUse.playing`) and the host answers that it runs (`askForGame`); otherwise the main menu opens. Closing the
player page means `menu`, a room closed by its host `closed`. The identity stays saved, so the player comes back as the
same one through "join as a player" or a new link to the same game.

## Changing the TV (Spectator) Screen

`http://<host>:8080/tv` is a read-only big-screen view (smart TV browser,
streaming stick, casted tab). It is a route of the same web bundle, so rebuild
it with `dart run tool/bundle_web_client.dart` when explicitly building a host;
the release pipeline does this automatically.

1. A TV connects with `WatchRequest` (`QuizClient.watch`), **never** `JoinRequest`: no roster entry,
   no clock sync, no submissions. The hub answers with `WatchAcceptedMessage` and the redacted snapshot.
2. The TV only ever renders the redacted snapshot; never add host-only data to it.
3. `lib/presentation/spectator/` renders on a fixed 1920×1080 canvas (`TvScreen`) scaled with `FittedBox`.
   Keep text ≥ 22 px, show at most 8 leaderboard rows and switch exhaustively over the sealed `Question` hierarchy.
   The question text goes through `TvPrompt`: a long prompt gets a smaller type size, it is never cut off.
4. `SpectatorSessionCubit` must keep reconnecting forever (the TV runs unattended) and keep the last snapshot.
5. `main()` decides via `isTvLaunchUri(Uri.base)` *before* `runApp`, because Flutter Web rewrites the address bar.
6. Guest Wi-Fi (`GuestWifi`, `GuestWifiCubit`) is host-owned and reaches TVs only as `GuestWifiMessage` from the
   embedded LAN hub; never put it into `GameState` or player snapshots, and never forward it through the internet relay.
   Before the first question the TV lobby shows it as a second large QR code, afterwards as a small corner code.
   Credentials live in secure storage (`GuestWifiStore`). Windows reads the connected network through
   wlanapi.dll (UAC/netsh export as fallback); Android cannot read Wi-Fi passwords, so the host imports the QR
   screenshot of the system "Share Wi-Fi" screen.

## TV instructions

* `tvInstruction` (`presentation/common/tv_instruction.dart`) tells the room what to do in the current phase, with one
  sentence per question kind in an exhaustive switch (a new kind must add its own). It is built from the guest
  snapshot only, never mentions the solution (or how many answers are right) and replaces the former "team answers" /
  "verbal" pills; the TV keeps its slot even when it is empty. Ordering items and matching terms are mixed on every device
  (`OrderingQuestion.displayItems`, `MatchingQuestion.displayLeftItems` / `displayRightItems` from
  `core/models/display_order.dart`: a seed per question, a platform independent generator, never the entered order;
  a forbidden order is mixed again, never rotated, so no other order is favoured, #138),
  so players, TV, host and preview show the same order and it never looks like the solution.

## Admin view sections

* `DashboardSection.required` marks sections the game cannot run without. The recovery status is optional and hidden by default: saving runs in `SessionRecovery` regardless of the section. `DashboardSectionGrid.forceVisible` still shows it first while a recovered game waits to be resumed or saving fails; never make resuming depend on a hidden section.
* `DashboardLayout.defaultOrder` (not the enum order) is the default position. The live round comes before the session access (phones show one column). It keeps the scoreboard and the corrections side by side in a running game; sections that only exist at times follow them. `dashboard_layout_test.dart` guards this.

## Ways to the main menu

* Leaving a game always leads to the main menu, never to the recovery page: `RecoveryGate` keeps the saved game and offers it
  there (`SavedGame`, button "Gespeichertes Spiel"); its page opens by itself only at the start of the app and has a "Hauptmenü"
  button, also when the save cannot be read. Before a new game is hosted the saved one is continued or discarded. A lobby
  nobody joined leaves no save (`SessionRecovery.discard`). The back arrow of the host must never be a dead end: without a
  save it asks.
* A player view that is the first page (invitation link, saved session) has no back arrow; it gets `PlayerPage.onHome`.
* Browser code never asks `isUndefined` / `isNull` of `dart:js_interop`: both throw in WebAssembly
  (`test/core/conditional_imports_test.dart`).
* The vote of a creative task is ended by `RevealRoundEvent` only (`RoundState.voting`); `EndRoundEvent` is ignored there.
