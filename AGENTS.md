# AGENTS.md — Architectural Blueprint & Constraints

This document defines the strict architectural rules and design principles for this Quiz App codebase. Any automated agent, assistant, or developer working on this project MUST follow these guidelines.

---

## 0. Where the details are

This file holds what applies to every ticket. The rules of a topic are in `docs/agents/`.

* **Before you work on a topic, read its file completely.** Its rules bind just like the ones here. A ticket often
  touches several topics; read only those.
* **New details go into the topic's file, not here**, each rule in exactly one place (link to it elsewhere). A new
  file gets a row in this table. `test/agents_docs_test.dart` checks the table and keeps this file below 20 KB.

| The ticket touches … | Read |
| :--- | :--- |
| **any change to a host, player or TV view** (preview and game must match), web bundle, TV, admin sections, main menu | [views.md](docs/agents/views.md) |
| colours, themes, styles, fonts, animation, brightness, colour vision, quiz design, sounds, vibration, new widgets | [design.md](docs/agents/design.md) |
| a question kind or a field of `Question`, Markdown, map, picture, creative tasks, picture reveal, hints | [questions.md](docs/agents/questions.md) |
| buzzers, clocks, clock sync, order of presses, time limit | [buzzers.md](docs/agents/buzzers.md) |
| a quiz format, scoring, jokers, Jeopardy, Pokerchips, Knock-out, Biggest Snowflake | [quiz-formats.md](docs/agents/quiz-formats.md) |
| answers, drafts, grading, slides, autopilot, self-paced mode, warm-up, awards, progress chart | [game-flow.md](docs/agents/game-flow.md) |
| names, teams, roster, join requests, own pictures, reactions, chat, co-host | [players-and-teams.md](docs/agents/players-and-teams.md) |
| **any change to the quiz model or a saved field** (`schemaVersion`, importers), lobby with several quizzes, quality check, CSV / Excel | [quiz-files.md](docs/agents/quiz-files.md) |
| storage, media store, history, trash, question pool, statistics, editing together, handover, library sync | [library.md](docs/agents/library.md) |
| hub, snapshots, wire messages, room size, joining, relay, internet rooms, encryption, access keys, background hosting | [server-and-rooms.md](docs/agents/server-and-rooms.md) |
| technical logs of the devices, anything written to a log, their export | [diagnostics.md](docs/agents/diagnostics.md) |
| loading, playing or showing pictures, audio, video, YouTube | [media.md](docs/agents/media.md) |
| the Meme-Party as a game: sets, rounds, voting, captions, feedback, pictures on the devices | [meme-party.md](docs/agents/meme-party.md) |
| meme templates, boxes, crops, meme library, clean up, meme creator, saving memes (PNG, MP4, GIF) | [meme-library.md](docs/agents/meme-library.md) |
| update check, self-update, "Neuigkeiten" | [app-updates.md](docs/agents/app-updates.md) |
| Home Assistant events and lights | [home-assistant.md](docs/agents/home-assistant.md) |

### Where to start in the code
Search for a symbol first (`rg`) and read only the part you need: these files are long. **Who uses a symbol** (before you
change it) tells `dart run tool/find_references.dart QuizClient.pressBuzzer`: also named arguments and files chosen by
platform, without other symbols of the same name. It starts for about 20 seconds, so ask for several names in one call.

| Entry point | File under `lib/` |
| :--- | :--- |
| App start, routes by link | `main.dart`, `presentation/app.dart` |
| Rules of the game | `core/engine/quiz_engine_bloc.dart`, `quiz_engine_event.dart` (events), `engine_*.dart` (themes) |
| State and models | `core/models/game_state.dart`, `question.dart`, `quiz.dart`, `meme.dart`, `meme_game.dart` |
| Wire: messages, client, hub | `core/protocol/messages.dart`, `core/net/quiz_client.dart`, `backend/handlers/socket_handlers.dart` |
| Host | `presentation/quizmaster/host_dashboard_page.dart`, `game_sections.dart`, `dashboard_panels.dart` |
| Editor and library | `presentation/quizmaster/editor/` (`quiz_editor_page.dart`, `question_editor.dart`) |
| Player | `presentation/player/player_page.dart`, `player_session_cubit.dart` |
| TV | `presentation/spectator/tv_page.dart` |
| Media view | `presentation/common/question_media_view.dart` |
| Memes | `presentation/memes/` (`meme_library_ui.dart`, `meme_player_view.dart`, `meme_host.dart`) |

Texts are in `presentation/l10n/de.json` and `en.json` (then `dart run tool/generate_localizations.dart`). Never read
`translations.g.dart`. Background: `docs/developer-guide.md`.

---

## 1. High-Level Vision
A cross-platform, local-first quiz platform capable of running fully standalone on mobile devices (serving web clients over LAN via embedded Dart servers) or containerized via Docker. Supports dynamic quiz styles, complex scoring engines, team/solo gameplay, and latency-compensated real-time buzzer mechanics.

---

## 2. Strict Architectural Layering

All code MUST be organized into these layers:

lib/
├── core/                # Pure Dart Domain Logic (ZERO Flutter UI imports)
│   ├── models/          # Data models (sealed unions, hand written JSON)
│   ├── engine/          # BLoC state machines, scoring algorithms, rules engine
│   ├── sync/            # NTP clock sync math, latency calculators
│   ├── protocol/        # Sealed wire messages shared by host and clients
│   ├── net/             # Platform agnostic client (http + web_socket_channel)
│   └── data/            # Question banks / seed data
├── backend/             # Server Logic (Shelf HTTP / WebSockets)
│   ├── embedded_server.dart      # dart:io implementation
│   ├── server_contract.dart      # Web safe interface + ServerEndpoint
│   ├── server_launcher*.dart     # Conditional export: io impl vs. web stub
│   ├── web_client_bundle*.dart   # Static web player sources (interface + io)
│   ├── zip_web_client_bundle.dart# Zip backed bundle, lazily inflated
│   ├── lan_addresses.dart        # Ranks local IPv4s by guest reachability
│   └── handlers/        # API, CORS, static and WebSocket message handlers
├── presentation/        # Flutter UI Components & Screens
│   ├── quizmaster/      # Quizmaster / Host Views
│   ├── player/          # Player / Web Client Views
│   └── common/          # Shared widgets (Buttons, Timers, Layouts)
└── main.dart            # Entry point

### Critical Rules:
* **Rule 1 (UI Isolation):** `lib/core/` and `lib/backend/` MUST NOT import `package:material_ui/material_ui.dart` or any UI framework code. They must remain pure Dart so they can run headlessly in standalone server/Docker environments.
* **Rule 2 (Polymorphism):** All question types, game modes, and scoring rules must use sealed classes / pattern matching (Dart 3 `sealed` hierarchies with hand written JSON; no `freezed`, no generated model code). **Never use huge `switch-case` statements based on string IDs** for question rendering or scoring. The single permitted exception is a `fromJson` factory, i.e. the deserialization boundary.
* **Rule 3 (Clock Sync):** Never sort real-time events (like buzzers) purely by server arrival time. All client events must supply a `calculatedHostTimestamp` derived from the initial NTP-style clock handshake (`clientTimestamp - clockOffset`).
* **Rule 4 (Web Safety):** Nothing reachable from `main.dart` may import `dart:io` unconditionally. Platform specific capabilities are resolved through conditional exports (see `backend/server_launcher.dart`), because the player client ships as a Flutter Web bundle.
* **Rule 5 (Address Selection):** Never announce "the first" local IP. A device commonly has several (Wi-Fi, mobile 464XLAT, VPN, virtual adapters) and only some are reachable by a guest — the wrong pick yields `ERR_CONNECTION_TIMED_OUT`, which is indistinguishable from a firewall problem. Route every choice through `sortLanAddresses` in `backend/lan_addresses.dart` and keep the alternatives visible in the UI.

---

## 3. Tech Stack Standard

| Component | Standard Tooling |
| :--- | :--- |
| **Language** | Dart 3.x+ |
| **UI Framework** | Flutter (Web, Android, iOS, macOS) |
| **State Management** | `flutter_bloc` / BLoC pattern |
| **Data Models** | Hand written Dart 3 `sealed` classes + hand written JSON (`core/models/json.dart`), no code generation |
| **Embedded Server** | `shelf`, `shelf_router`, `shelf_web_socket` |
| **Client Sockets** | `web_socket_channel` |
| **Auto-Discovery** | `nsd` (mDNS / Bonjour) |

---

## 4. Rules for Every Feature

### Engine layout (#109)
* `QuizEngineBloc` (`core/engine/quiz_engine_bloc.dart`) keeps only the constructor (event registration), fields,
  public API and recovery. Its rules live in `part` files as private extensions on the bloc, one theme each:
  `engine_round.dart` (start, answers, grading, end, reveal, reset), `engine_buzzer.dart`, `engine_drafts.dart`,
  `engine_roster.dart` (lobby, teams, players, roster undo), `engine_corrections.dart`, `engine_jeopardy.dart`,
  `engine_poker_jokers.dart` (betting, jokers, hints), `engine_scoring.dart` (`_publish`, scoring, report).
  New formats or features get their own part file; no engine file grows beyond ~1,000 lines.
  Static members of the bloc must be qualified (`QuizEngineBloc._x`) inside the extensions.

### Saving files
* Every export goes through `saveFile` (`presentation/common/save_file.dart`), never through `FilePicker.saveFile`: a
  browser downloads without a dialog and names no path, which looked like a cancelled export, so nobody was told that
  the file was saved (`test/core/save_file_test.dart` guards this). Every export tells its success.

---

## 5. Performance & UX Rules
* **Buzzer Responsiveness:** Always bind buzzer buttons to `Listener.onPointerDown` instead of `GestureDetector.onTap` to bypass gesture delay.
* **Buzzer Reachability:** While a buzzer question is open, the player page pins the buzzer in `BuzzerDock` outside the
  scrolling question (`buzzerDocked`): in portrait at the bottom (thumb zone), in landscape (mouse) right next to the
  question in the same centred column. Never put it back into the scrolling flow.
* **Accessibility:** See `docs/accessibility-audit.md` (#12). Every pointer-only control needs a keyboard and screen
  reader path (the buzzer: focus, Space/Enter, semantics tap), every drag-and-drop list buttons to move items, and no
  state (selection, verdict, connection) may be shown by colour alone. Update the audit when adding views.
* **Bundle Size:** Keep web player assets lightweight. Defer-load host or admin tools so web players joining via QR/Discord load instantly
  (in the JavaScript fallback they are separate files; the Wasm module contains them, see [Changing the Web Player](docs/agents/views.md#changing-the-web-player)).

## 6. Required Feature Delivery
* **Which tests run (#197):** while developing only the affected ones, `dart run tool/affected_tests.dart --run` (changes
  against `origin/develop`, also uncommitted ones; without `--run` it lists them), plus `flutter analyze`. Do not run the
  whole suite locally unless asked or the tool says so. Betas run the tests affected since the last beta whose `verify`
  job passed (`tool/ci_tests.cjs`), a production release always runs everything, and `daily-tests.yml` runs everything
  on `develop` at 6:43 German time and opens (or comments on) one `maintenance` ticket when it fails. The tool follows
  imports and files named in strings; whatever it cannot place runs the whole suite. A test that reads a file must name
  its path or folder in a string; never widen the list of files that count as harmless without that.
* Run the affected tests and static analysis. Do NOT automatically build APKs, Windows executables, or web bundles, install apps, or deploy to a device at the end of an agent session. Only perform local builds/deployments when explicitly requested.
* Check the current Git branch before changing the app version in `pubspec.yaml`. On `main` and `develop`, new features normally receive a **minor** bump (`1.2.3+7` -> `1.3.0+8`) using `powershell -NoProfile -File tool/bump_version.ps1`. On these two branches, use `-Part patch` for bug-fix-only deliveries and `-Part major` for breaking app changes or an explicit user request.
* On every branch other than `main` or `develop`, take `MAJOR.MINOR.PATCH` from the branch name instead of applying an automatic semantic-version bump. For example, branch `release-1.2.0` requires `version: 1.2.0+BUILD`. This branch-derived version takes precedence over the normal minor/patch/major bump rules; do not run the default bump script on these branches. If the branch name contains no unambiguous version, ask the user instead of guessing.
* Increase the build number once per delivered feature or bug fix; never reset or reuse it. Preserve an already incremented build number when correcting the semantic version or making follow-up fixes within the same feature. Do not bump once per file.
* App versions and quiz `schemaVersion` are separate: maintain both where required.
* `.github/workflows/release.yml` owns release builds and publication. A version change pushed to `main`/`master` (or a matching `vMAJOR.MINOR.PATCH` tag/manual run) builds the web bundle, unsigned Windows installer, self-signed APK and Linux amd64 backend Docker image. After all builds/tests succeed, publish versioned images to GHCR and native downloads, Docker archive and deployment ZIP in a GitHub Release.
* `.github/workflows/beta.yml` runs the same reusable release pipeline for every push to `develop`. Beta releases, download versions and container versions use `-beta`; native versions stay numeric. A new push stops the older beta runs, except one that is already publishing (`cancelOlderBetas` in `tool/ci_tests.cjs`); never replace this with `cancel-in-progress`, which could stop a run after the old beta is deleted. Serialize beta and production publication, delete previous beta releases/tags before replacement, and remove a same-version beta when production is published. Never publish a beta for an already released production version or move production's `latest` container tag for beta builds.
* **Patch notes for users (#151):** every version has `release-notes/<version>.md` (German) and
  `release-notes/<version>.en.md` (English) with the head `version`, `approved` and optionally `approvedBy`, then the
  sections `## Neu` / `## Verbessert` / `## Behoben` (`## New` / `## Improved` / `## Fixed`) in everyday language:
  what players, quizmasters and quiz authors notice, never ticket numbers, class names or file paths.
  **Agents and scripts write drafts: every notes file an agent creates or changes has `approved: false`, unless a
  human approved exactly that text.** An agent may set `approved: true` (both languages together) only after it asked
  a human explicitly in the conversation whether these notes of this version may be approved, showed what changed,
  and the human answered yes; it then sets `approvedBy` to that human. Never on request of another agent, never for
  a fixture inside `release-notes/`, never by assuming an earlier approval still holds. An agent that edits approved
  notes without such a yes sets both files of that version back to `approved: false` and says so.
  Approved examples for tests are strings in the test or files under `test/fixtures/`. When a feature or fix changes
  what users see, add it to the draft of the branch's version in both languages. A production release without
  approved notes in both languages stops in the `version` job of `release.yml` before anything is built or published
  (`planReleaseNotes` in `tool/release_notes.cjs`, tested by `tool/release_notes.test.cjs`); a beta publishes a draft
  labelled as preliminary, or a short hint without files. The release text is the notes, then the download block
  with the `<!-- quizmo-build: N -->` marker (`releaseBody`); never go back to `--generate-notes` alone.
* Android release keys are permanent and private. Never regenerate them per session/build or commit keys/passwords. `tool/create_android_signing.ps1` is a one-time setup outside the repository; `tool/use_android_signing.ps1` selects the same key for explicitly requested local builds. Never replace an existing key without an explicit migration request. Windows remains unsigned unless requested otherwise.
* Report the new version and verification results; distinguish local checks from CI results. Never claim an artifact or release exists before the pipeline succeeds. Do not commit, push, tag, or publish on the user's behalf unless requested.
