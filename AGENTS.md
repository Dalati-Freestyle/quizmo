# AGENTS.md — Architectural Blueprint & Constraints

This document defines the strict architectural rules and design principles for this Quiz App codebase. Any automated agent, assistant, or developer working on this project MUST follow these guidelines.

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

## 4. Guidelines for Adding Features

### Adding a New Question Type
1. Add the domain model as a new `final class` of the sealed `Question` in `lib/core/models/question.dart` (hand written `toJson`, a tag in `Question.fromJson`, `redacted()` for the solution).
2. Update the `QuizEngineBloc` state handler to process answers/scoring for this question type.
3. Add a dedicated widget inside `lib/presentation/player/questions/` that accepts this specific question model.
4. Add a dedicated renderer in `lib/presentation/quizmaster/` if special host controls are needed.

### Questions are format independent (Jeopardy and future formats)
A *quiz format* (`QuizFormat` in `lib/core/models/quiz_format.dart`: `StandardFormat`, `JeopardyFormat`, `PokerFormat`, `SnowflakeFormat`, `KnockoutFormat`) only decides **how the question bank is presented and played**. It never owns question content.

* **Every question kind must work in every format** (the Meme-Party plays no questions at all, see below; the one exception is Biggest Snowflake, which needs a finite answer set; it asks the question through `Question.supportsUniqueness` instead of naming kinds). A Jeopardy cell references a `Question` by id and may hold *any* subtype — multiple choice, buzzer and every kind added later. Format code (`jeopardy.dart`, the Jeopardy parts of `QuizEngineBloc`, `JeopardyBoardView`, the editor board panel) must **never** `switch` on or special-case a concrete question type. Behaviour that differs per kind belongs to the `Question` hierarchy or to the existing exhaustive switches (round monitor, TV stage, player view).
* **Everything that hangs on a question belongs on `Question`, not on a format.** Future attachments such as audio, video or images (question *and* solution side) are fields of the `Question` base class, are serialized in `Question.toJson` / `baseJson` and must be redacted in `Question.redacted()` until the reveal. Because they sit on the question, every format gets them for free; do not add per-format media fields.
* **Formats only override what is format specific.** On a board the points come from the *row* (or the Daily Double wager) and replace the question's own `ScoringRule` (`QuizEngineBloc._ruleFor`); everything else (time limit, solution, buzzer fairness, clock sync) stays the question's business.
* A new question kind must be added to `kQuestionTemplates` (`question_editor.dart`) so that it can be created from a board cell,
  and to `convertQuestion` (`question_conversion.dart`, both directions through its neutral essence) so that the kind of
  an existing question can be changed in the editor. A conversion never guesses a solution and lists every loss before
  the editor asks; the change only applies with "Save question".
* Bulk editing (`QuestionBulkEdit`, editor → "Fragen gemeinsam bearbeiten") only touches the framing of a question (time limit, soft/hard, category, scoring, media details, kind specific options), never its text, answers or solution. A new kind decides in the exhaustive switch of `QuestionBulkEdit.apply` which kind specific options it takes.

### Adding a New Quiz Format
1. Add a case to the sealed `QuizFormat` (plus its `fromJson` tag) and increase the quiz `schemaVersion`. A file without a `format` entry stays a standard quiz when imported by the corresponding older-schema importer.
2. Put its static layout/rules in a pure Dart model and its live bookkeeping in a nullable field of `GameState` (see `JeopardyState`). Strip everything secret in its `redacted()` (e.g. Daily Double positions); `GameState.redactedForPlayers` must call it.
3. Drive it through new `QuizEngineEvent`s in `QuizEngineBloc`; cover the rules with tests under `test/core/engine/` before wiring UI.
4. Validate it in `Quiz.validationErrors()` (the sealed `switch` forces you to).
5. Add the host panel, the TV stage and the player view; TV and player screens render from the redacted snapshot only.

### Jeopardy format
* Board = categories (columns) × rows; `rowPoints` gives the points per row, categories may hold different numbers of cells (missing cells are empty). Rules per quiz: `penalizeWrongAnswers`, `allowSteal`; optional Daily Double flag per cell.
* The quizmaster clicks the cell the picking team asked for (`SelectJeopardyCellEvent`); the pick rotates through the teams after every question (`SetJeopardyTurnEvent` overrides it). A Daily Double first waits for `PlaceDailyDoubleWagerEvent`; the wager is capped by `QuizEngineBloc.maxDailyDoubleWager`, a miss always costs the wager and a Daily Double can never be stolen.
* The picking team answers first; with `allowSteal` a miss (or an unanswered question) restarts the question for the *other* teams (`JeopardyState.isStealRound`). The last answer of a team counts (see *Team answers*).
* `StartRoundEvent` / `NextQuestionEvent` are routed through the board in a Jeopardy session; do not bypass it.

### Engine layout (#109)
* `QuizEngineBloc` (`core/engine/quiz_engine_bloc.dart`) keeps only the constructor (event registration), fields,
  public API and recovery. Its rules live in `part` files as private extensions on the bloc, one theme each:
  `engine_round.dart` (start, answers, grading, end, reveal, reset), `engine_buzzer.dart`, `engine_drafts.dart`,
  `engine_roster.dart` (lobby, teams, players, roster undo), `engine_corrections.dart`, `engine_jeopardy.dart`,
  `engine_poker_jokers.dart` (betting, jokers, hints), `engine_scoring.dart` (`_publish`, scoring, report).
  New formats or features get their own part file; no engine file grows beyond ~1,000 lines.
  Static members of the bloc must be qualified (`QuizEngineBloc._x`) inside the extensions.

### Adding Scoring Rules / Team Modes
* Implement rules inside `lib/core/engine/scoring_rules.dart`.
* Always write unit tests under `test/core/engine/` for any new scoring rule or team aggregation logic before connecting it to UI components.

### Adding/Editing a Quiz
1. Keep the reusable aggregate in `lib/core/models/quiz.dart`: hand-write its JSON on top of `json.dart`, including its `schemaVersion`; do not introduce generated model code.
2. Reuse `Question.fromJson` / `Question.toJson` and `Team.fromJson` / `Team.toJson`. The only string-to-subtype dispatch belongs at those deserialization boundaries; editor rendering and validation must exhaustively pattern-match the sealed hierarchy.
3. Validate an imported file fully before calling the repository. A malformed file, an unknown tag or an invalid multiple-choice solution must leave the persisted library untouched; regenerate IDs on collision instead of overwriting an existing quiz.
4. Keep persistent storage and file transfer behind conditional exports. Nothing reachable from `main.dart` may import `dart:io` unconditionally; browser persistence must work or fail loudly with an actionable explanation.
5. The host must receive the selected `Quiz` before it creates its `QuizEngineBloc`. Never swap a question bank into an already running engine: keep the existing engine, clock-sync and buzzer guarantees intact.
6. One lobby, several quizzes (#141, #143): the next quiz of a lobby gets a **new** engine
   (`hostEngineFor(quiz, lobby: LobbyCarry.after(...))` in `host_dashboard_page.dart`), never a swapped bank. Players
   (same ids, connection state, clock offsets, resume tokens), teams (a solo quiz drops them), the host's session
   settings and the recovery id go over; `EmbeddedQuizServer.replaceEngine` / `SocketHub.replaceEngine` hand every
   open connection to it (read credentials and co-hosts adopted, new snapshot, chat and media offer to every device).
   The recovery of the old quiz closes before the next one starts (`SessionRecovery(continuesLobby:)`).
   `GameState.lobbyTotals` (`LobbyTotals`, `core/models/lobby.dart`, public) is the overall standing in place points
   (n for the winner of n participants), so every format counts the same; an aborted quiz does not count.
   Ask `GameState.isOver` whether a game was played to its end: a Meme-Party ends with `MemePhase.finished` and keeps
   its own final views, without `isFinished`.
   `LobbyTotalsView` shows it on the host's end banner, the TV lobby and the player's final page.

### Quality check (#5)
* `checkQuizQuality` (`core/engine/quiz_quality.dart`, pure Dart, read-only) returns `QualityFinding`s: severity
  (`error` blocks the start, `warning` can be confirmed), a message key with arguments and the affected `QuizPart`
  (`core/models/quiz_part.dart`, sealed: details, format, teams, questions, one question, slides, jokers, design).
* There is **one** validation: every blocking error is a message of `Quiz.validationIssues()` (the located form of
  `validationErrors()`, same order), plus "nothing to play" (no questions, empty Jeopardy board). Never copy a
  validation rule into the check; a new rule beyond the validation is a warning unless the game provably cannot run.
* A new question kind must add its cases to `minimumAnswerTime` and `_kindFindings`, a new format to the format
  `switch` of `checkQuizQuality`, a new joker, media kind or `DesignWarning` to theirs (all exhaustive, no
  `default`). A new `QuizPart` must be led to in `QuizEditorPage._openPart` and named in `qualityPartLabel`.
  Document every rule in `docs/quality-check.md` and cover it in `test/core/engine/quiz_quality_test.dart`; new
  messages go into both catalogs. The check never needs a schema change.
* Views (`quizmaster/quality_check_view.dart`): the editor's "Qualität prüfen" shows `QualityCheckPanel` for the
  draft as it was checked (never live, never saving; "Erneut prüfen" runs it again), `confirmQuizStart` is the gate
  behind "Host this quiz" in `QuizLibraryPage` (first quiz and next quiz of a lobby). Connections, devices and media
  hashes stay with the tech check.

### Local storage and imports (#125)
* Quiz library, question pool, version history and meme library are small **index documents** (`MediaDocuments`,
  first key `"mediaStore":1`) in their stores; every medium lives once, unchanged, in the shared `MediaStore`
  (`core/data/media_store.dart`: `FileMediaStore` folder `media/<aa>/<id>` in the apps, `IndexedDbMediaStore`
  database `quizmo-media` in browsers, `sharedMediaStore`). Assets are written as references through
  `MediaAsset.collectInto` and read back through `MediaAsset.provideFrom` (raw bytes, `MediaAsset.raw`, no Base64,
  no re-hash of trusted store media). Saves run in `MediaStore.exclusive`, write only unknown ids, then the index;
  `PersistentQuizRepository.save` splices one quiz into the raw index. The history reads media only for a restore
  (`QuizHistoryRepository.restoreVersion` / `restoreTrashed`). `sweepSharedMedia` removes unreferenced media (from the
  main screen, half a minute after the start). An old document with embedded media moves over on first load; the
  old document stays as `library.before-media.json` (IndexedDB key `library-before-media`).
* **The meme library never holds its pictures in memory** (apps): its assets are `MediaAsset.stored` with a
  `FileMediaSource` (`MediaDocuments.decode(onDemand: true)`, `MediaStore.sourcesOf`); `bytes` reads the file when
  somebody looks and keeps it only weakly, so never store `asset.bytes` of many templates, and ask `aspectRatio` (reads
  the first 64 KB) instead of the bytes. Imports put every checked picture aside at once (`MediaStaging.keep`, folder
  `media-incoming/` next to the store, cleared with the next start) and the save renames it into the store
  (`MediaStore.writeAssets` / `adopt`); archives are written one picture after the other (`writeMemeArchive`). Browsers
  have no synchronous storage and keep everything in memory. `tool/bench/meme_import_bench.dart --stage` measures it.
* Long imports show `runWithProgress` (`common/progress_dialog.dart`); deep code reports steps through
  `Progress.report` (`core/data/import_progress.dart`), the media store reports every stored medium. Heavy parsing
  runs in `runInBackground`. Measurements: `tool/bench/` and `docs/performance.md`. Views call
  `computeInBackground(topLevelFunction, message)` instead: a closure inside a `State` takes the widget tree along and
  the isolate refuses it (#159). Tests run background work inline; cover a new job once with
  `runBackgroundWorkInline = false` (`test/presentation/meme_duplicate_check_test.dart`).
* Media from files are raw (`MediaAsset.upload` hashes once and keeps the bytes; Base64 only when a file or the wire
  asks). In the apps meme ZIPs are read entry by entry inside the background isolate (`decodeMemeArchiveFile`), never
  held in the UI isolate. Never catch `Object`/`Error` around media checks: running out of memory is no damaged file.

### Undo, versions and trash (#108)
* `QuizEditorCubit` keeps an undo/redo stack of drafts (every `_replaceDraft`; typing in one field within 1.2 s is
  one step; Ctrl+Z / Ctrl+Y / Ctrl+Shift+Z and buttons). Every save adds a version to `QuizHistory`
  (`core/data/quiz_history.dart`, own store `quiz-history/` / IndexedDB `quizmo-quiz-history`): the last 20 per quiz,
  each with `VersionChanges` (questions changed/added/removed, settings). Media bytes are stored once per SHA-256 id
  and shared by all versions and the trash. Restoring a version saves it as a new one; the history is never cut.
* Deleting a quiz moves it to the trash first (`QuizLibraryCubit.delete`, `restoreTrashed`, `purgeTrash`); a restored
  quiz whose id is taken gets a new one. `historyFor` uses an in-memory history for in-memory libraries (tests).

### Editing together (#93)
* Local first: the owner's editor shares the open quiz ("Gemeinsam bearbeiten", `CollabOwner`). The app serves it in
  the LAN (`backend/collab/collab_server_io.dart`, port 8090, web editor + socket + media ranges), the browser opens a
  room on its own internet relay (`CollabRelay`); the link (`?view=collab&collab=<token>`) ends with the session when
  the owner stops or leaves the editor. Collaborators open the normal `QuizEditorPage` in the browser
  (`CollabEditorPage`, deferred) with every right except ending the session; the owner's app saves (valid states
  right away, one version when sharing ends).
* `core/collab/`: `CollabSession` (authoritative quiz, locks per question with a 2-minute grace after a disconnect,
  once-only change ids), `CollabOp` (`diffQuiz` / `applyOp`: replace, insert, remove, reorder, settings with the
  `settingsHash` they started from), `CollabHub` (token, frames, chunked uploads, media), `CollabClient` (resends
  unconfirmed changes, holds back states while own changes are under way). A question opened in the editor is locked
  (`QuizEditorCubit.beginQuestionEdit`); refusals are shown, never silently overwritten. Quiz files are unchanged.
  Simultaneous typing in the same field (CRDT) is not implemented.

### Quiz file versions and compatibility
* Every change to the quiz model MUST increase the integer `schemaVersion`, including additions or changes to question types, related data types, scoring, media, format rules, serialized fields, or the meaning of saved values. Pure UI changes or error handling that do not change quiz content or its interpretation do not require a schema bump.
* Every exported quiz file MUST include its explicit integer `schemaVersion`. Select the matching importer at the deserialization boundary; never guess a version when it is missing or silently truncate a fractional version.
* Maintain a dedicated importer for EVERY schema version that has existed. When adding a new schema, add its importer and update ALL older importers to convert their files into the latest in-memory quiz model, supplying defaults or migrations as needed. Never remove old importers or silently drop questions, solutions, scoring, or media.
* Maintain one exporter and update it to write ONLY the latest schema and its version number. After importing an older file, saving or exporting it writes the latest schema; historical export implementations are not required.
* If a quiz file requires a schema newer than the installed app supports, stop the import before touching persistence and explicitly prompt the user to update Quizmo and retry. Treat malformed versions and other invalid content as validation errors, not update requests. Compatibility means newer apps can read all older files; older apps must clearly request an update for newer files.
* Cover compatibility with fixed fixtures from older releases and round-trip tests that include question and solution media. Invalid imports must leave the library untouched.
* The portable format is a single `*.quizmo.json` document: quiz metadata, format rules, teams, questions, solutions, and uploaded media bytes (Base64, MIME type, SHA-256 ID). YouTube and map attachments retain their references; their remote content is not embedded.
* Since schema 11 uploaded media have **no size limit** in the model, imports and downloads. The 20 MiB
  `maxMediaBytes` is only the editor's default upload limit, lifted by the advanced setting
  (`MediaUploadSettingsStore`). Players and TVs fetch media in `mediaChunkBytes` ranges and the relay host
  caps every response to that size (`serveMedia(maxBodyBytes:)`); never reintroduce a whole-file transfer.
* `docs/ai-quiz-guide.md` (German) and `docs/ai-quiz-guide.en.md` (English) describe the file format for AI assistants and ship in the app (settings → "Quiz mit KI erstellen", in the app language). Every schema bump MUST update both descriptions and examples; `test/core/data/ai_quiz_guide_test.dart` fails until both guides state the new `schemaVersion` and all their examples import cleanly. Team colours are palette names (`TeamColor`), never colour codes.

### Question pool
* `QuestionPool` (`core/models/question_pool.dart`, #4) keeps questions independently of quizzes with tags, difficulty
  and source; persisted by `QuestionPoolRepository` in its own store (file `question-pool/`, IndexedDB
  `quizmo-question-pool`) and exported as `*.quizmo-pool.json` with its own `schemaVersion` (the quiz schema). Older pool
  documents go through the quiz importers (`QuestionPool._migrate`), newer ones ask for an update; imports are validated
  completely before they are merged, ids are regenerated on collision.
* The pool holds every question of every quiz automatically: opening it runs `QuestionPool.syncFrom` over the library
  (new questions are added with `origin` and source, a changed quiz question replaces its copy unless it was
  `editedInPool`, same content is never added twice, nothing is removed). There is no "add to pool" button.
  The pool is a menu entry of the main screen (`RoleSelectionPage`), not part of the library.
* Gaps (`PoolGap`: no tags, difficulty, category) are filter chips; selected entries are completed together
  (`QuestionPool.completeMetadata`). Category fields of the editor also offer the pool's categories (`PoolCategories`).
* Pool and quizzes exchange **independent copies** (`QuestionPool.copiesForQuiz`, `addAll`); a change in one never
  changes the other. A new question kind needs no pool code, but must round-trip through `Question.toJson`/`fromJson`.
* Random quizzes (`QuestionPool.draw`, `RandomQuizPlan`): per-tag counts first, then the rest; never a question twice,
  only questions a standard quiz accepts (`fitsStandardQuiz`), optionally only unused ones (`PoolEntry.timesUsed`,
  counted whenever a copy goes into a quiz). A too small pool is reported (`RandomShortfall`), never padded.

### Saving files
* Every export goes through `saveFile` (`presentation/common/save_file.dart`), never through `FilePicker.saveFile`: a
  browser downloads without a dialog and names no path, which looked like a cancelled export, so nobody was told that
  the file was saved (`test/core/save_file_test.dart` guards this). Every export tells its success.

### Table import (CSV / Excel, #105)
* Format and rules for users: `docs/table-import.md` (table format version `kQuestionTableVersion`; independent of the
  quiz `schemaVersion`). Everything that reads or writes tables is pure Dart in `core/data/table/` and web safe:
  `csv_table.dart` (encoding detection, separator detection, RFC 4180 parser, `encodeCsv`), `xlsx_table.dart`
  (`archive` + `xml`; first sheet only), `table_file.dart` (`readTableFile`), `question_table.dart` (`TableField`,
  `TableKind`, `TableMapping`, `detectMapping`, `convertTable`), `question_table_export.dart` (template, export).
* **Nothing is guessed, nothing is dropped silently.** An empty cell is the model default; a filled cell that cannot be
  understood is a row error (`TableIssue`), as are ambiguous solutions, ambiguous numbers (`1.500`), date cells and
  formula errors. Rows are converted independently: a faulty row never blocks the others. Every converted question
  passes `Quiz.validationErrors` before it counts as valid. A file whose encoding is not certain is refused
  (`TableFileException`), never shown garbled.
* Messages are German keys with `{n}` placeholders (`TableIssue`, `TableFileException`); `TableField`/`TableKind`
  arguments are translated by the UI (`tableIssueText`). A new message needs both catalogs.
* Cells are plain text: prompt and admin note go through `escapeMarkdown` on import and `markdownToPlain` on export.
  `encodeCsv` neutralises formula cells (`=`, `+`, `-`, `@`, tab, CR → leading `'`), `restoreCell` undoes exactly
  that on import; keep both in step (round-trip tests in `test/core/data/table_import_test.dart`).
* A new question kind stays "not importable" until it gets a `TableKind`, a converter, an export branch, a template
  row and a section in the document; kinds without one must be named in `_unsupportedKinds` so the error is clear.
  The export is an exhaustive `switch` over `Question` and lists what it leaves out or loses (`TableExport`).
* UI: `presentation/quizmaster/table_import/` (`showTableImport` returns the chosen rows and stores nothing; the pool
  page and the editor apply them, the editor as one undo step via `QuizEditorCubit.addQuestions`). Files go through
  `pickTableFile`/`exportBytesFile` behind the `quiz_file_transfer.dart` conditional export. Row states are icon plus
  word, never colour alone. Fixtures in `test/fixtures/table/` are byte exact (`.gitattributes`); the three
  `fragen_excel*` files were saved by a German Excel.

### Question statistics (#104)
* `PoolEntry.stats` (`QuestionStats`: games, scored answers, accuracy sum, answer time, top wrong answers, no player
  names) grows after every finished real game: `HostDashboardPage` calls `recordQuestionStats` (never the preview),
  which builds the game's statistics from the session report (`questionStatsOfGame`) and merges them through
  `QuestionPool.withGameStats` (sync first, then match by origin or content). Snowflake and ungraded answers count as
  `unscored`; a team without answer is one miss; buzzer questions only count attempts.
* Thumbs (#173): after the end players rate played questions (`RateQuestionEvent`, one per player and question, `null`
  withdraws). `GameState.questionRatings` is host-only, a player gets the own ones in `PlayerAnswers.ratings`; report and
  pool only hold counts (`QuestionStats.thumbsUp` / `thumbsDown`). They change until the lobby moves on, so
  `recordQuestionRatings` runs then (next quiz, played again, dashboard closed), apart from the answers; never for the
  preview or a Meme-Party.
* `suggestedDifficulty` is only offered ("Vorgeschlagene Schwierigkeit übernehmen"), never applied. Pool exports ask
  whether to include the statistics (`QuestionPool.withoutStats`); older pools simply have none. The host report names
  the hardest and easiest question (`extremeQuestions`).

### Markdown
* Since quiz schema 15 `prompt`, `adminNotes`, hint texts and slide texts are Markdown (`markdown_text.dart`:
  `markdownRuns`, `markdownToPlain`, `escapeMarkdown`). Display them with `QuizMarkdown` (links open only for the host),
  edit them with `MarkdownField`, and use `markdownToPlain` wherever only plain text fits (lists, reports, CSV, PDF,
  notices). Every other field stays plain text, and player input is never Markdown.
* Importers of schema 14 and older escape the four fields, so old quizzes look as before; a recovered game with an
  older quiz escapes its slides too.

### Map questions
* `LocationQuestion` (quiz schema 16): target, optional `targetLabel`, radii `fullPointsKm` / `zeroPointsKm` (linear in
  between, great-circle distance from `core/engine/geo.dart`) and the players' start view. The target and its label are
  part of the solution and redacted. `LocationMap` (flutter_map + OpenStreetMap) is shared by editor, players and the
  result (`LocationResultView`); a tap only sets a marker, the button sends. The place search (`PlaceSearch`,
  Nominatim) runs in the editor only, on an explicit search, with nothing but the search words.

### Picture questions (#99, schema 22)
* `ImagePinQuestion`: the first `ImageAttachment` of `media` is the picture (`picture`); target `areas` (`PinArea`,
  rectangle or ellipse in picture coordinates 0–1) are the solution and redacted; `falloff` gives partial points by
  the distance to the nearest area. Answers are `ImagePinAnswer(x, y)`.
* `Question.stageMedia` is what media areas show (players, TV, host); the picture is left out there because
  `PinPicture` (`common/pin_picture.dart`) shows it with marks and areas. Serving, preloading and redaction keep using
  `media`. Keyboard path: a 5 × 5 grid (`pinSpotLabel`, A1 = top left). Results: `ImagePinResultView`.

### Step by step picture reveal (#100, schema 23)
* `Question.pictureReveal` (`PictureReveal`: mode, duration or the time limit, steps, `deductPoints`) belongs to the
  base class, so every kind and format has it; it uncovers `Question.ownPicture` (the first image of `media`).
* The host computes the hidden stages once (`picture_stages.dart`, package:image, JPEG ≤ 720 px) and puts them into
  `RoundState.revealStages`; guests get references only. `visibleGuestMedia(game, hostNowMicros:)` serves the
  stages up to one ahead of the current one and the original only after the reveal is over (or the round revealed),
  so the original can never be fetched early. Stages follow the host clock from the answer clock's start
  (`RoundState.revealStageAt`); views read it through `HostClock` (player cubit, TV estimate, engine on the host) in
  `PictureRevealBuilder`, used by `QuestionMediaView(revealRound:)` and `PinPicture`.
* `deductPoints` scales positive points by `RoundState.revealPointShareAt` of the answer's host timestamp (down to a
  quarter), like the hint deduction.

### Creative tasks (#101, schema 24)
* `CreativeQuestion` (`creativeKind` drawing/photo, `judging` host/vote) has no solution; text is always accepted
  instead of a picture (keyboard path). Pictures are uploaded in ≤ 48,000-character pieces (`UploadChunkMessage`,
  frames stay below 64 KB) and stored only in memory for the round on stage (`engine.creativeUploads`, PNG/JPEG,
  ≤ 600 KB, never logged, not in report or recovery); a `CreativeAnswer` may only reference its author's upload.
* When the answers close, `_withGallery` builds `RoundState.gallery` (mixed order); guests get it without authors
  and without `votes` until the reveal, and `visibleGuestMedia` serves its pictures from then on. With `vote`
  closing starts the vote (`RoundState.voting`, `CastVoteEvent`, one vote per team or player, never for the own
  entry); the host's reveal ends it and `accuracyFor` gives the share of votes. `host` judging uses the grading
  dialog with a picture preview. Drafts are not supported (only handed in pictures count).

### Quiz design (#97, schema 26)
* `Quiz.design` (`QuizDesign`, `core/models/quiz_design.dart`): logo (image `MediaAsset`), accent and background
  colour (24 bit RGB, `#RRGGBB` in files) and a `QuizFont` (system fonts only: no font files and no font licences
  in the repository; browsers without the font show the standard one). The empty design is the normal look and is
  not written to files.
* `GameState.design` is public; guests get it through `QuizDesign.forGuests` (logo as reference with aspect ratio),
  the logo is always in `visibleGuestMedia`. Text colour is chosen automatically (`prefersLightText`), so the editor
  only warns about the accent and team colours (`QuizDesign.warnings`); warnings never block saving.

### Meme-Party (#116, schema 27)
* `MemeFormat` is the one format without questions: it plays meme template **sets** (`MemeSetRef`: fixed set id +
  version UUID). It is the documented exception to "every question kind works in every format"; meme rounds never
  enter the question pool, question statistics or the self-paced mode. A meme quiz has no teams, jokers or slides.
  Hosting one needs no quiz: the library opened for hosting offers "Meme-Party ohne Quiz starten", which hands back an
  unsaved quiz without sets; `prepareMemeHosting` asks for them as before every party.
* Templates (`MemeImage`, `core/models/meme.dart`): the picture bytes are stored **unchanged** (no re-encoding), the
  id is their SHA-256 and the **text boxes belong to the picture** (one picture, one set of boxes everywhere).
  PNG, JPEG, WebP and, since schema 28, GIF (`image/gif`, plays through `Image.memory`) and silent MP4 loops
  (`MemeImage.isVideo`, played muted and looping by `MemeView` on every device, not governed by `MediaPlayback`).
  A video may carry a still `poster` (PNG/JPEG/WebP; `name.poster.jpg` next to `name.mp4` in folders and ZIPs):
  lists draw `MemeStill` (never a player; its `MemeStillImage` decodes the first frame at the drawn size, so a GIF does not play in a list; a GIF is marked „GIF“ and plays while held down). `MemeSetPage` searches template names (`memeNameMatches`: every word, case and accents ignored), box detection and duplicate hashes use `MemeImage.stillBytes` (a GIF's
  first frame, a video's poster); the duplicate merge keeps the video or animated GIF. GIF is not offered for
  question media; an older-schema file with a GIF asset is rejected (`Quiz._fromJsonV27`).
  `MemeSet.versionId` changes with every picture added or removed (renaming and box edits keep it). Local quizzes
  follow their sets (`withCurrentSetVersions`); hosting needs every set in the quiz's version.
* The `MemeLibrary` (own store: file `meme-library/`, IndexedDB `quizmo-meme-library`, shared through
  `MemeLibraryAccess`) exchanges sets and meme quizzes as `*.quizmo-memes.zip` (`core/data/meme_archive.dart`: a
  folder per set with `set.json` and a sidecar `<picture>.json`; plain folders become new sets). Imports
  (`core/data/meme_import.dart`) never store a picture twice; a known set is aligned (default), merged (similar new
  pictures only when selected, duplicate check `core/engine/meme_duplicates.dart`), copied or skipped; box conflicts
  take the local or the imported boxes, never a mix. A broken or newer archive imports nothing.
* AI tagging skill: `docs/ai-meme-guide.md` / `.en.md` (settings → "Meme-Vorlagen mit KI taggen", app language)
  teaches an AI to write `quizmo-meme-boxes.json` (own `version`, `core/data/meme_box_suggestions.dart`), matched
  by file name; applied on the set page (tagged pictures only when asked) or read along with a folder/ZIP import.
  `test/core/data/ai_meme_guide_test.dart` reads every example of both guides; keep them in step.
* **Pictures never travel through the game.** Every device renders memes from its own library (`MemeView`); the wire
  carries template ids, boxes and texts only. The exceptions below load single pictures beside the game. **TVs** (#192): a
  LAN host (never the relay: `WatchAcceptedMessage.memePictures`) serves a watching TV the pictures it shows, one by one
  and never ahead (`MemeState.mayShowOnTv`: the meme on stage, results, played rounds), through the picture route below
  with the TV's own read credential (`x-quizmo-tv`, `SessionAccess.spectatorOf`; a player's credential never works there);
  `TvMemePictures` / `MemeServerPictures.forTv` in the TV page. Players
  report their sets (`MemeSetsAction`); devices without them are not dealt in and see an import button.
* **Sets from the host in the LAN** (#209): the embedded LAN host (never the relay or the preview) offers each of
  the party's local sets as an archive of its own beside the game (`?set=<id>`: `GET /api/memes/archive?check=1`
  only says whether the party plays it and writes nothing, `GET /api/memes/archive` answers `202` while the file is
  written, then `/api/memes/archive/file` in ranges of at most `mediaChunkBytes`; `meme_archive_handler.dart`,
  `FileMemeArchiveOffer` writes one archive at a time, once per set version, into a temporary file in the
  background). Never offer all sets as one archive: a browser holds a download in memory, and a party's sets
  together reached 3 GB. The player's card offers "Vom Host herunterladen" only when the host answers
  (`MemeHostDownload`, `MemeArchiveClient`, `fetchInRanges` with SHA-256 check), fetches and imports the missing sets
  one by one through `importMemeZip`, and a browser refuses a set above `memeHostDownloadBrowserLimit` with a hint to
  use the app or the ZIP import. Nothing of it goes over the socket.
* **Meme pictures from the LAN host (experimental, #211):** host switch `MemeStreamingSettings` (Settings →
  Experimentell, read when a LAN room opens, never the relay) sets `MemeState.streamed` (`SetMemeStreamingEvent`).
  Then every player is dealt in, the engine draws each player's next template plus reroll candidates ahead
  (`MemeState.upcoming` / `rerollQueue`, host-only, `engine_meme_stream.dart`), and `personalizedFor` names what the
  device loads now (`prefetch`: own template + 3 candidates, in the vote the meme on stage + 3). Pictures come from
  `GET /api/memes/picture/<sha256>` (`meme_picture_route_io.dart`: joined players only, `x-quizmo-player`
  credential, only what `MemeState.mayStream` allows, 3 parallel per player, streamed from the media store file).
  Devices use `LanMemeStore` (memory LRU, SHA-256 check) through `MemeServerPictures.forParty(lan:)` and a disk cache
  (`meme_picture_disk.dart`: IndexedDB `quizmo-meme-stream` in browsers, the only storage on plain `http://192.168…`;
  a folder in the apps; device switch `MemePictureCacheSettings`), emptied when the device leaves the party. With the
  switch off nothing of it runs. Measurements: `docs/performance.md` section 4, `tool/bench/meme_stream_host.dart`.
* **Hosting in the background (#212):** while a room is open the Android host runs `HostService` (foreground service
  `specialUse`, notification, partial wake lock, Wi-Fi lock), started and stopped by `HostServerCubit` through
  `hosting_keepalive.dart`; without it Android freezes the app and every guest loses the host.
* Large exports in the apps are written into a temporary file and saved with `saveFileFromPath`
  (`common/save_file_path.dart`; Android copies the file as a stream in its own save dialog, #210); never hand a
  whole meme archive to `saveFile` outside the browser.
* **Server sets** (#116, encrypted since #228): an installed app that has the library key plays fixed sets of its own
  server without importing them (`SealedMemeStore`, app-wide `MemeServerAccess`, always `null` in browsers; `problem` says
  why a known server offers none). A quiz still stores plain `MemeSetRef`s (no schema change): `memeSetPlaysFromServer`
  decides at host time from the catalog, `memePartyState` / `memeStateFor` build the templates from the set's metadata, and
  the result is the runtime field `MemeState.serverSetIds`, which is **host-only**: guests see sets like any other and
  report them missing. They play while the host sends the pictures: always in the LAN (`HostServerCubit._sendsMemes`), in
  internet rooms only encrypted; otherwise `MemeHostPanel` says so. Pictures are loaded **one by one, by id, when the
  state shows them** (`MemePictureBytes` inside `MemeServerPictures`, the device's own library first; still placeholder,
  automatic and manual retry; `renderMemeResult` for saving): never preload a set, and never put an id into a guest
  snapshot earlier than before. Lists of templates must build lazily (`MemeTemplateReviewPage`, `MemeSetPage` builds only
  the rows on screen). Box changes of a server template apply to the running game only.
* Engine: `engine_meme.dart`, state `GameState.meme` (`MemeState`): guests get `forGuests` (anonymous slots, no
  authors or ratings before the round result), each player `personalizedFor` (own template, texts, rating,
  `ownMemeOnStage`). Template choice `pickMemeTemplate` (least handed in, then least seen by the player); voting
  order `memeVotingOrder` (random; the best of several orders balances the host-only `MemeState.votingLateness`, #139); points
  `memeRoundPoints` in `scoring_rules.dart` (rating points × (1 + multiplier × approval), × share of memes rated,
  minus the buddy deduction; a Meme Buddy counts as `MemeScoring.buddyLikes` likes, 1.5 by default, #213). Rating points, multiplier, buddy deduction, "no time limits" and "Bewerten ohne Zeitlimit" are host settings
  (`SetMemeScoringEvent`, `SetMemeNoTimeLimitsEvent`, `SetMemeManualVotingEvent`), not part of the quiz.
  Rounds, times, rerolls and extra texts are the quiz's defaults (`MemeFormat`) that the host may override for the
  session in `MemeHostSettings` (`SetMemeRoundSettingsEvent`, #160, kept in `MemeState`, so recovery restores them):
  they apply at once, a changed time counts from `MemeState.phaseStartedAtMicros` (a time already over closes the
  phase like any expiry, 0 lifts the clock), rounds never fall below the rounds played, and rerolls and extra texts
  already used stay (`MemeState.extraTextsThisRound` / `allowedExtraTexts` keep the higher limit for the round).
  A meme rated by everybody (or whose time ran out) stays for `memeVotePause` (`MemeState.votesCompleteAtMicros`);
  ratings in that pause still count, players see their rating at once and are told when one came too late (#136,
  #137). With `manualVoting` the vote has no clock and waits for the host; the autopilot closes writing and moves
  the vote on when no clock does (`nextAutopilotStep`, #135).
* Views: `MemeHostPanel` (live round) and `MemeHostSettings` (questions section) in `buildGameSections`,
  `MemePlayerView` (deferred) in `PlayerGameColumn`, `TvMemeStage` in `TvScreen`; the host-only export of the meme
  quiz with its sets sits in the session access section.
* Captions (#140): a player may remove boxes of the template from the own meme (`MemeEntry.removedBoxes`, not even
  the default text shows) and size own boxes freely (`MemeTextBox.resizedBy`, handle and buttons). What a finished
  meme shows comes from `memeShownTexts` only (`MemeView` outside the editor, `renderMemePng`): removed boxes and
  boxes without any text are left out. A box suggestion leaves removed boxes out too.
* Template feedback: while captioning a player rates the own template (`MemeTemplateVerdictAction` →
  `MemeState.templateVerdicts`) and may hand in the own extra boxes as a box suggestion (`suggestBoxes` →
  `MemeBoxSuggestion`: the template's boxes plus the extras, no texts). Both are host-only (a player sees the own
  verdict) and survive a reset. The host reviews them in `MemeTemplateReviewPage` (button in `MemeHostSettings`,
  filters all / rated bad / suggestions); applying (`ApplyMemeBoxesEvent`, between rounds only) changes the library
  and the running game. `MemeResult.boxes` keeps the boxes a meme was rated with, so later changes never move texts.
* Crops (#214): `MemeCrop` is the part of a picture to show; the picture itself is never cut, so GIFs and videos work
  and the id stays. `MemeImage.crop` belongs to the template like its boxes, `MemeEntry.crop` to one meme (`null`: as the
  template, `MemeCrop.full`: all of it); suggestions, proposals and clean up edits carry theirs. **Boxes and extra texts
  always stand on the part that is shown**: move them with `remapMemeBoxes`, set both together with
  `MemeImage.withLayout`, and take what to draw from `memeEntryLayout` / `MemeImage.boxesIn`; every `MemeView` outside of
  `.entry` gets its `crop` explicitly. Text box detection and AI files speak about the whole picture. In files and on the
  wire (`layoutToJson`) `boxes` stay on the whole picture for apps before 1.10.1. Tool: `meme_cropper.dart`.
  Since 1.8.1 the feedback of every party also goes into the meme library (`MemeLibrary.feedback`,
  `MemeTemplateFeedback`: good/bad counts and box proposals, equal proposals add up, no player names; never in an
  archive): the host dashboard saves it once per engine when the party ends, the lobby moves on or the dashboard
  closes (`memeFeedbackOf`). `MemeFeedbackPage` (library menu "Vorlagen-Feedback ansehen" and the notice above the
  sets) is the one place to react across all sets: filters bad / proposals / all, apply or drop a proposal
  (`applyProposal`), discard feedback, remove templates from every set (`removeTemplates`, several at once).
* Counts of a template (#219, #220): reviews in the clean up (kept or edited, once per applied clean up), rerolled and
  used (a meme handed in with it; `MemeState.rerolledCounts` / `handedInCounts`, host-only). Every count is kept **per
  device** (`own` and `others` by device id) and only grows, so `mergedWith` takes the larger one and a repeated sync
  counts nothing twice. Never add up two libraries.
* Shares of the sets (#164, schema 29): `MemeFormat.weights` (0–100 per set id, empty = by size), overridden for the
  session by `SetMemeWeightsEvent` (`MemeState.weights`, `quizWeights` to go back, both host-only). `MemeState.templates`
  stands set by set and `setSizes` says how many belong to each (a template in several sets counts for the first);
  never reorder it. `pickWeightedMemeTemplate` draws the set first, then by the usual rules. Views: `meme_set_shares.dart`.
* Download links (#161): `MemeState.downloadLinks` (by set id, `allSetsLink` for all; session only, public, checked by
  `downloadLinkOf`), set with `SetMemeDownloadLinkEvent`, shown on the card of a player who lacks sets.
* Merging sets (#198): `MemeLibrary.mergeSets` makes a new set (new id, every template once) and moves the old ones to
  the trash; quizzes follow through `withMergedSets` (`MemeLibraryAccess.update(follow:)`), the dialog is
  `mergeMemeSets` (`meme_merge_dialog.dart`), opened from the library menu and from a set's menu.
* Clean up (#196): `MemeCleanupPage` (library menu "Meme-Vorlagen aufräumen") shows one template after the other;
  rules are pure Dart in `core/engine/meme_cleanup.dart`: `memeCleanupQueue` (by `memeCleanupPriority`, all weights in
  `MemeCleanupWeights`, #221: new proposals, mostly bad, then often drawn away; reviewed, rated, good and used ones last;
  the card names `memeCleanupReason`),
  `MemeCleanup` (decisions, edits, undo) and `applyMemeCleanup`, the only write (one step, at most one new version per
  set). `deleteTemplates` also drops the picture unless a set in the trash needs it. A kept template is marked
  (`MemeTemplateFeedback.reviewedAt` / `reviewedBad`) and comes back only with new bad verdicts (`openBad`, also the
  "bad" filter of the feedback page) or proposals. Every swipe has a button and a key. Every decision is remembered in a
  small store of its own (#200, `MemeCleanupProgress`, file `meme-cleanup/`, IndexedDB `quizmo-meme-cleanup`), never by
  saving the library; `MemeCleanup.resume` goes on at the same template and drops what left the library.
* Meme creator (#206, main menu "Meme erstellen", `memes/meme_creator_page.dart`, deferred): one meme without a party.
  Templates come from the library and, in apps with the key, from the server sets (metadata first, pictures only for
  tiles on screen; a server video shows its poster). `MemeCreatorEditor` treats every box alike (template boxes move,
  resize and go like added ones, at most `memeMaxBoxes`) and shares `meme_box_controls.dart` with the party's caption
  editor and the box editor. The file comes from `renderMemeFile`; sharing goes through `meme_share.dart` (conditional
  export: share_plus in apps, the Web Share API in browsers, the button only where files can be shared; a browser may
  want a second tap after a long export). An own picture is offered to the library once after saving
  (`askToKeepMeme`, `MemeLibrary.withOwnTemplate`): with its boxes, never with the texts; quizzes follow the set.
* Saving memes: `meme_render.dart` draws template and texts into one PNG with the same layout as `MemeView`
  (`renderMemePng`, at most `memeRenderMaxSide` px, a GIF's first frame, a video's poster) from the device's own
  library; every results card saves one meme, `MemeExportAllButton` (host panel, player final page) zips all rounds.
  A template that moves gives a file that moves (#147, `renderMemeFile`), by default an **MP4** (`MemeMotion.mp4`: H.264,
  yuv420p, BT.709, no sound, index in front), on request a GIF (`MemeMotion.gif`; `askMemeMotion` in the party, a choice
  in the meme creator). The video keeps size, crop, frame times and number of frames of the template (`memeVideoSize`:
  even sides, at most `memeVideoMaxSide` px, at least `memeVideoMinSide` because Windows refuses less than 48). Only the
  device's own codecs encode it (`memeVideoEncoder`, conditional export `meme_video_encoder_*.dart`; never add a codec
  library): Windows Media Foundation (`windows/runner/meme_video.cpp`, FFI), Android MediaCodec with OpenGL
  (`MemeVideo.kt`), browsers WebCodecs. WebCodecs exists on secure pages only, so a player on a LAN host
  (`http://192.168…`) has no encoder. One frame is held at a time: video templates are transcoded natively in one go, the
  frames of GIF and WebP templates are drawn here and handed over one by one (`MemeVideoWriter`).
  `core/data/mp4.dart` reads size, turn and frame times of a template, moves the index to the front and writes the MP4 of
  the browser. Library templates are never converted (their id is the SHA-256 of the file).
* Without an encoder, or when it fails, the meme becomes a GIF (`core/data/meme_gif.dart`, octree palette, at most
  `memeGifMaxSide` px and `memeGifMaxFrames`, composed in `runInBackground`; frames of videos from
  `captureMemeVideoFrames`: browsers through a canvas, Windows `video_frames.cpp`, Android `VideoFrames.kt`, #217) marked
  `MemeFile.noVideo`; where not even that works it is a PNG marked `MemeFile.frozen`. Every save, share and export must
  say both. The texts come from the same painter as the PNG. Tests put a `FakeMemeVideoEncoder` into `memeVideoEncoder`;
  `meme_video_export_test.dart` runs the encoder of Windows when `QUIZMO_MEDIA_DLL` names a library built from
  `meme_video.cpp`, `video_frames.cpp` and `video_reader.cpp`.

### Changing the Web Player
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

### Preview and real game must behave the same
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

### App updates (#85–#88)
* Installed apps (never browsers) ask GitHub Releases on start (`AppUpdates`, switch in the settings,
  `UpdateSettings`); the rules are pure Dart in `core/models/app_release.dart` (`findUpdates`): production apps are
  offered newer production releases and only *hear* of a newer beta in the settings, beta apps get newer betas
  (also a higher build of the same version) and the production release of their version. The channel is the
  build-time `--dart-define=QUIZMO_CHANNEL=beta|production` and the beta build number is the
  `<!-- quizmo-build: N -->` marker in the release notes; both come from `release.yml`, keep them.
* Self-update (`self_update.dart`, conditional export) always verifies the download against `SHA256SUMS.txt`.
  Windows runs the setup with `/SILENT /RELAUNCH=1` (the installer restarts Quizmo, `ShouldRelaunch`), Android
  hands the APK through the `updates` FileProvider to the system installer (`installApk`, asks once for
  "Install unknown apps"). Never install anything unverified and never send user data to GitHub.
* Browsers link to the apps (`AppDownloadLink`, `AppDownloadTile`); Chrome on Android explains the touch feedback
  setting that blocks `navigator.vibrate` (`_TouchFeedbackHint`), because a web page cannot open it.

### Patch notes in the app (#151)
* The files of `release-notes/` ship unchanged as assets (`- release-notes/` in `pubspec.yaml`; keep the folder
  flat and free of other files, there is no copy step). `core/models/release_notes.dart` (pure Dart) reads them:
  `ReleaseNote.parse` (strict head, `approved` only for exactly `true`), `releaseNotesFor` (newest first; a version
  is approved only when both languages are valid and approved; broken files are skipped) and
  `releaseNotesProblems` (`test/core/data/release_notes_files_test.dart` reads every file). The same rules are in
  `tool/release_notes.cjs` for the pipeline; change both together.
* Settings → "Neuigkeiten" (`ReleaseNotesPage`, deferred, hosts and players, also in the web player) lists them
  with `QuizMarkdown` in the app language (German → `.md`, otherwise `.en.md`). Production builds show approved
  notes only; beta builds (`ReleaseChannel.current`) also show drafts, marked "Entwurf" with icon and text.
* The release text carries the notes between `<!-- quizmo-notes:de -->` / `<!-- quizmo-notes:en -->` markers;
  `AppRelease.notes` reads them and "Was ist neu?" of the update hint shows them (`showUpdateNotes`), a release
  without them opens its page. Notes must not contain the words `quizmo-build` or `quizmo-notes`.

### Home Assistant (#111)
* Quizmo fires `quizmo_*` events through the Home Assistant REST API (`core/net/home_assistant.dart`,
  `HomeAssistantSender`: fire and forget, queued with a gap, oldest dropped). Devices are controlled by automations in
  Home Assistant (`docs/home-assistant.md`), never by Quizmo.
* Events come from `quizmoEvents(before, after)` (`core/models/quizmo_events.dart`) over **redacted guest snapshots**
  (TV view) plus the answer clock marks (`quizmoTimeMarks`); never derive one from host-only data. Only the real host
  sends (`HomeAssistantBridge` in `HostDashboardPage`, never the preview, players, TVs or the relay). Address and token
  are per host device in secure storage (`HomeAssistantStore`), not part of the quiz.
* Light setup (#202): `HomeAssistantLights` (`core/net/home_assistant_lights.dart`) reads the lights and writes the one
  automation `quizmo_lights` (`quizmoLightAutomation`, pure) through the interface of Home Assistant's automation editor;
  `HomeAssistantLightsDialog` is its view. Chosen lights, mood and a fingerprint stand in the automation's own
  `variables`, so nothing is stored in Quizmo, and a changed fingerprint means edited by hand: ask before overwriting.
  Only chosen lights are targeted, `rgb_color` only for lights with colour, nothing flashes faster than twice a second.
  A new event the lights should react to needs a trigger and an effect there. `quizmo_game_aborted` (reset, or the host
  leaves: `HomeAssistantSender.closeWith`) gives the lights back.

### Vibration
* "Du bist dran" vibrates with the per-device `VibrationSettings` strength (`VibrationStrength`: Aus/Leicht/Normal/Stark,
  pure data patterns) through `vibrateDevice` (`common/device_vibration.dart`, conditional export): `navigator.vibrate`
  in browsers (its `false` is reported as blocked), the vibrator service on Android (`quizmo/system` channel, `VIBRATE`
  permission). Never go back to `HapticFeedback.vibrate`, which is a 50 ms tick. Failures are shown, never swallowed
  silently; on iOS the setting stays visible but disabled. The device check tap also tests (and unlocks) vibration.

### TV instructions
* `tvInstruction` (`presentation/common/tv_instruction.dart`) tells the room what to do in the current phase, with one
  sentence per question kind in an exhaustive switch (a new kind must add its own). It is built from the guest
  snapshot only, never mentions the solution (or how many answers are right) and replaces the former "team answers" /
  "verbal" pills; the TV keeps its slot even when it is empty. Ordering items and matching terms are mixed on every device
  (`OrderingQuestion.displayItems`, `MatchingQuestion.displayLeftItems` / `displayRightItems` from
  `core/models/display_order.dart`: a seed per question, a platform independent generator, never the entered order;
  a forbidden order is mixed again, never rotated, so no other order is favoured, #138),
  so players, TV, host and preview show the same order and it never looks like the solution.

### Co-host remote control (#98)
* The host offers access in the session access section (`CoHostAccessPanel`, host-only): `engine.coHosts`
  (`CoHostRegistry`) holds one random token and the rights (`flow` or `corrections`); revoking replaces it and the hub
  disconnects every co-host. The link is the player address with `?view=cohost&cohost=<token>` (keeps `session` and
  `quizmo_key`), opened by `CoHostPage` (deferred import in `app.dart`).
* A co-host connects with `CoHostRequest`; only that authorised connection receives `CoHostSnapshotMessage` with
  `GameState.coHostView()` (host data without media bytes) – never put host data into player or TV snapshots.
  Commands are the sealed `CoHostCommand` (`core/engine/co_host.dart`), mapped by the hub to the same engine events as
  the host's buttons (the bloc orders concurrent commands); `PointsCommand` needs the corrections right.

### Changing the TV (Spectator) Screen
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

---

### Broadcasts and room size (#121)
* `SocketHub` encodes the shared guest snapshot once per broadcast (`GameSnapshotMessage.encodedGame`); only
  personalized parts are built per connection. Broadcasts go out at most every `SocketHub.broadcastInterval` (40 ms:
  the first change at once, later ones together at the end of the window). Never order anything by send time.
* Room size (#152): `RoomLimits` (`core/models/room_limits.dart`) replaces the fixed 128. `devices` counts every
  socket (players, TVs, co-hosts), `reservedScreens` of them are kept for TVs and co-hosts, so players (and lobby
  browsers) get at most `limits.players` places; a device beyond gets `roomFull` with the number in force and the log
  warns. Default 128 devices / 8 kept, allowed 2 to `RoomLimits.maxDevices` (300, the largest step the load test
  ran). The host sets it under Settings → advanced (`RoomLimitSettings`, `RoomLimitSettingsStore`; applies to the next
  room that is opened); the relay reads `QUIZMO_MAX_ROOM_DEVICES` (`InternetServer.maxGuestsFrom`, invalid values
  stop the start) and tells the host (`maxDevices` in the `room` message): `RelayHost` uses the smaller of both. Keep
  128 as default wherever nothing was measured (Android host, relay in a container, real Wi-Fi); never raise a default
  without a run of the load test on that kind of host.
* Join line (#152): join requests go through `SocketHub._joinLine`. The hub starts at most `joinBatchSize` joins per
  turn of the event loop (so buzzer presses and clock probes get their turn during a stampede), holds the room's
  snapshot while joins are under way (at most `joinBroadcastHold`, so a stampede is a few snapshots instead of one
  per join) and tells everybody who waits that the host is alive (`JoinQueuedMessage` with the number of joins ahead,
  repeated every `joinLineHeartbeat`). Never make a join wait for the save of the joins before it: all joins under
  way share the next save (a first version let them in group by group and was twice as slow, with slow storage far
  worse). The line orders admissions only: never derive anything about the game (buzzer, answers) from it. `QuizClient` counts its join timeout from the last
  sign of life, not from the request, and repeats a failed attempt with `RetryBackoff` (exponential, with jitter; a
  refusal by the host is final and never retried). Reconnects of the player page use the same backoff. Clients before
  1.9.0 ignore `joinQueued` like every unknown server message and keep their fixed 10 s timeout.
* Snapshot size (#152): guests get the score history of the question on stage only (`ScoreState.forGuests`, in
  `GameState.redactedForPlayers`; the whole history once the game is finished or in the final review), so a snapshot
  no longer grows with every question. Never put a list that grows with players × questions into the guest snapshot.
  Clients that send `snapshotDeltas` with `JoinRequest` / `WatchRequest` (every `QuizClient` since 1.9.0) get only
  the top-level fields of the guest game that changed since their revision (`GameDelta`: revision, base, removed;
  the frame's `game` holds just those fields, `players` stays empty) plus a `RosterDelta` (revision, base, upsert,
  remove). The hub keeps the last `_rosterLogLength` changes of both; a client further behind (new socket, resync)
  gets everything, a personalized game (poker stakes) is always sent whole. `QuizClient` merges fields and roster
  before anybody sees the snapshot and sends `SnapshotResyncRequest` when a delta does not fit or does not read.
  Older clients get the whole game as before; never stop sending it to clients that did not ask.
  `test/backend/snapshot_delta_test.dart` checks after every step that the merged game equals the guest snapshot.
* Relay fan-out (#152): a `RelayHost` groups the snapshots of one broadcast by their shared part (`SplicedFrame`:
  head + shared game + tail) and sends `{"type":"spliced","shared":…,"frames":[[id,head,tail],…]}` once; the relay
  joins the frame per guest. Only when the relay announced `fanout` in its `room` message; otherwise whole frames.
  Any other frame to the relay flushes the group first, so every guest keeps the order of its frames.
* A snapshot waits for the save of the game (`persistRecovery`). Never drop it only because a newer change came
  meanwhile (`_broadcastCommitted` skips it only when it would repeat the last one): large rooms have large save files,
  and a room that changed faster than the host saved heard nothing while it stayed busy (#152,
  `test/backend/broadcast_under_load_test.dart`).
* Load test: `tool/bench/load_test.dart` (steps up to 500, `--stampede` for everybody at the same instant), results
  in `docs/performance.md`; rerun it when touching the hub. `test/backend/join_stampede_test.dart` is its small fixed
  step for CI: it checks outcomes (nobody turned away, buzzer order by host timestamp), never timings.

## 5. Performance & UX Rules
* **Buzzer Responsiveness:** Always bind buzzer buttons to `Listener.onPointerDown` instead of `GestureDetector.onTap` to bypass gesture delay.
* **Buzzer Reachability:** While a buzzer question is open, the player page pins the buzzer in `BuzzerDock` outside the
  scrolling question (`buzzerDocked`): in portrait at the bottom (thumb zone), in landscape (mouse) right next to the
  question in the same centred column. Never put it back into the scrolling flow.
* **Accessibility:** See `docs/accessibility-audit.md` (#12). Every pointer-only control needs a keyboard and screen
  reader path (the buzzer: focus, Space/Enter, semantics tap), every drag-and-drop list buttons to move items, and no
  state (selection, verdict, connection) may be shown by colour alone. Update the audit when adding views.
* **Bundle Size:** Keep web player assets lightweight. Defer-load host or admin tools so web players joining via QR/Discord load instantly
  (in the JavaScript fallback they are separate files; the Wasm module contains them, see *Changing the Web Player*).

* `StartRoundEvent` / `NextQuestionEvent` are routed through the board in a Jeopardy session; do not bypass it.


### Design system ("circus at night")
* Widgets come from `package:material_ui/material_ui.dart` (with `cupertino_ui` and the translations of both,
  `GlobalMaterialLocalizations.delegates`), never from `package:flutter/material.dart` or `flutter_localizations`: those
  are the deprecated copy inside Flutter, whose widgets do not see the app's theme (`test/core/conditional_imports_test.dart`).
  A package that still uses the old `Theme` falls back to its defaults; give it its colours explicitly.
* One source of truth: `presentation/common/quizmo_theme.dart` (`buildQuizmoTheme`, `QuizmoSpace`, `QuizmoRadius`,
  `QuizmoMotion`, `QuizmoColors`, `QuizmoFonts`, `QuizmoBackdrop`, `MarqueeLights`). Views take colours from
  `colorScheme` and `QuizmoColors`, never hex values or `Colors.*` (content such as team colours, QR codes, map and
  pin marks excepted), and distances from the tokens. Marquee gold is `primary` in the dark theme and
  `QuizmoColors.marquee` wherever a fill must be gold in both themes; big-top red (`tertiary`) is the rare accent
  (leader, urgent clock, player at the buzzer); errors are rose. The poster face (`textTheme.display*`) is only for
  the few biggest titles, never for prompts.
* Painted building blocks in `presentation/common/circus.dart` (`TicketCard`, `AwningBand`, `Spotlight`,
  `MarqueeFrame`, `FuseBar`): TV, the player's big moments and entry screens; dashboard, editor and settings stay calm.
* Nothing animates without end (tests use `pumpAndSettle`, the TV runs unattended) and everything respects
  `QuizmoMotion.reduced`. Decoration is hidden from screen readers; colour is never the only signal.
* Fonts are bundled (`assets/fonts/ui/`, Latin subset, OFL) so LAN guests get them from the host.
* Styles for every mode (#149): `LookStyle` (`core/models/look_style.dart`) is the circus plus the party styles:
  sticker wall (party standard), group chat, arcade, retro desktop, gallery, front page, comic, instant photo or
  video tape. Every style works in the quiz and in the Meme-Party. The host sets the session's style
  (`GameState.lookStyle` for a quiz, default circus, picked in `SocialHostControls`; `MemeState.style` for a party,
  picked in `MemeHostSettings`; both through `SetLookStyleEvent`, `SetMemeStyleEvent` stays for the party; host
  settings, not part of the quiz); `GameState.sessionStyle` is the one to read. The TV always follows it; every
  device may keep it ("Wie die Spielleitung", default) or pick its own in the settings (`LookStyleSettings`,
  `LookStyleChoice`). `QuizDesignTheme.of(game, followDevice:)` applies it (players follow the device, the TV and
  the still TV preview do not): the circus of a quiz is the app's own theme, every other style (and every style of a
  party, the circus included, `CircusSkin`) is a `MemeLook`. `MemeState.shuffleStyle` (`SetMemeStyleShuffleEvent`)
  lets the engine pick another style for every round after the first. A style is a theme plus a `MemeSkin`
  (`presentation/memes/meme_skin.dart`, one file per style in `memes/skins/`, mapped in `memeSkinFor`): palette,
  backdrop, the frame of a meme, clock, progress marks, how a meme arrives and the effects for a vote and a winner.
  `memeLookTheme` builds the theme from the same component themes (`buildQuizmoTheme(scheme:, colors:, plain:)`)
  and sets `QuizmoColors.decorated` to false, which keeps every painted circus block plain; quiz views in a style
  therefore only take its palette and type. The host dashboard and the meme views wrap themselves in
  `MemeLook(style:)`, pushed library pages in the gallery; a quiz design still sets accent, background and font.
  Pickers show `LookStylePreview` cards (`LookStylePicker`). Meme views never ask for the style: they build from
  `MemeFrame`, `MemeClock`, `MemeHighlight`, `MemeProgressDots`, `MemeBackdrop`, `MemeEntrance`, `MemeFx` and
  `MemeCountUp` (`meme_look.dart`). All motion is one-shot (a controller that ends, started by a changed
  `trigger`, optionally after a `delay`: the TV reveals a result from the last place up) and is skipped with
  reduced motion. On the TV a party sounds like its style: `memeSting` (`core/models/tv_sounds.dart`, guest
  snapshots only, silent with the sounds off) picks arrive, vote or win, `GameSounds` plays
  `assets/sounds/meme/<style>_<sting>.wav`. The sounds are synthesized: change or add them in
  `tool/generate_meme_sounds.dart` and run it. A new style: a value in `LookStyle`, a skin, a case in
  `memeSkinFor`, its name in both catalogs, its three sounds in the generator; only bundled fonts.
* Style of the app (#162): `AppLookSettings.style` (device setting "Stil der App", circus by default) themes the
  `MaterialApp` (`appLookTheme`), so every page and dialog outside of a game inherits it as palette and type only.
  `AppLook` stands above the `MaterialApp`: `MemeLook` without a style (meme library, box editor, template review)
  takes `AppLook.styleOf`, and every theme built inside reads `AppLook.brightnessOf`, never the brightness of the
  theme around it (a style may exist in one brightness only). `MemeSkinData.app` marks that look, so a session's style
  still replaces it. TV and TV preview never take it over.
* Brightness (#188): `AppLookSettings.brightness` (dark by default, light, like the system) per device, in and outside of
  a game; skins with a `fixedBrightness` and a quiz design's background win. The TV follows `GameState.tvLight`
  (host switch "TV hell", `SetTvLightEvent`, not part of the quiz) unless its address says `?theme=` or somebody presses T;
  `TvCanvas` shows the same. Every style must read in both: `test/presentation/app_look_test.dart` checks the contrasts.
* Colour vision (#163): `ColorVision` (`core/models/color_vision.dart`, pure Dart: simulation, `distance`, palettes) is a
  device setting (`AppLookSettings.vision`) and, for the TV and its preview, the host setting `GameState.tvColorVision`
  (`SetTvColorVisionEvent`). It reaches views through the theme (`QuizmoColors.vision`, status and error colours in
  `buildQuizmoTheme`). Never paint `Color(team.colorValue)`: use `paintedTeamColor(context, …)`. Files, snapshots,
  protocol and PDF keep the normal colours. `test/core/models/color_vision_test.dart` guards the distances; change the
  palettes only together with it.
* To look at a change, render it: `test/support/design_shots.dart` (`shot(...)`, real fonts) in a throwaway test with
  `flutter test --update-goldens`; do not commit the pictures.

### Game sounds
* Every device plays them: TVs, players (`PlayerPage`) and the host (`HostSounds` around dashboard and preview), all
  through `GameSounds` (`common/game_sounds.dart`). Each device is muted with `SoundSettings` (settings → "Töne", on by
  default); `GameState.tvSounds` (host setting, default on, `SetTvSoundsEvent`, switch "Töne" in `SocialHostControls`,
  not part of the quiz) switches them off for everybody. `tvSting(before, after)` and `TvStingCues` (`core/models/tv_sounds.dart`, pure Dart) decide from
  redacted guest snapshots only; the first snapshot after a (re)connect is a baseline and stays silent. The still
  TV preview and the players inside the quiz preview never play (the host around them does); the TV also follows
  `MediaVolume`. Playback failures are swallowed because the sounds only add to what the screen shows.
* `SoundOutput` (`common/sound_output.dart`, conditional export): Web Audio in browsers (one gesture anywhere releases
  the page), just_audio without audio focus in the apps (the phone's music keeps playing). While a browser locks the
  sound, the TV says so (`SoundLockedHint`) and the host gets the `MediaBlockedReport`. Tests hear
  `FakeSoundOutput` (`soundOutputOverride` in `flutter_test_config.dart`).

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
* `.github/workflows/beta.yml` runs the same reusable release pipeline for every push to `develop`. Beta releases, download versions and container versions use `-beta`; native versions stay numeric. Serialize beta and production publication, delete previous beta releases/tags before replacement, and remove a same-version beta when production is published. Never publish a beta for an already released production version or move production's `latest` container tag for beta builds.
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

### Private servers (Basic Auth + access links)
* The relay never authenticates itself; a reverse proxy does (`deploy/Caddyfile.basic-auth`). With
  `QUIZMO_ACCESS_KEY` set, `InternetServer` passes the key to the host socket only, and `RelayHost` appends
  `?quizmo_key=` (`kAccessKeyParameter`) to the invitation and TV links. The proxy trades it for a cookie.
* `sessionUri` keeps `quizmo_key` (like `session`) so TV QR codes and player reconnects carry it. Never send the
  key to players over the protocol and never log it.

### Internet room after a lost connection
* The relay derives the room id from a secret key (`_roomIdOf`, SHA-256) and sends the key to the host socket only
  (`key` in the `room` message, which also announces the capability). A host that lost its connection opens
  `/relay/host` again and sends `{"type":"resume","key":…}` to get its old room back; it works without any state, so
  also after a relay restart. Never put the key into a link, a log, a save file or anything a guest receives.
* Close codes: `3001` tells guests that the room is closed for good (the host sent `{"type":"end"}`, or the room is too
  old), any other code that they should keep trying. `RelayHost.stop` must send `end`. While the host is away the room
  is only listed in `_waiting` (`/status` stays 200 for `hostGrace`; 503 instead of 410 during `restartGrace`).
* `RelayHost` keeps endpoint and link (`isReconnecting`), pauses the game and goes on with the saved time once
  everybody who was connected is back, at the latest after `playersReturnTime`; a game that was paused before stays
  paused. An unanswered ping counts as a lost connection.

### Pokerchips format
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
* All question kinds use the same team chip accounting. A team is settled exactly once per question, with its valid answer (see *Team answers*); buzzer teams are settled individually. Reset restores starting chips. Players and TV use redacted snapshots, and unrevealed poker answers must not be broadcast.

### Team answers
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

### Internet games from the apps (#229)
* Installed apps host in the LAN (default) or on an own server (`InternetHostStore`, `presentation/settings/internet_host/`,
  secure storage; `HostPlacePicker` in `ServerControlPanel`). `HostServerCubit(relayAccess:)` reads the choice at every start:
  `null` is `createEmbeddedServer`, otherwise a `RelayHost` on that origin; a browser always hosts on the server of its
  page. Views ask `endpoint.publicUri`, never `kIsWeb`, whether the room is an internet room.
* `RelayAccess` / `RelaySignIn` / `probeRelay` (`core/net/relay_access.dart`): the probe runs before every start and after
  every failed way back (`RelayHost.onReconnectFailed`) and never follows redirects. `HostServerState.signInNeeded` offers
  the sign-in; a renewed one is used by the next attempt, room and link stay. `RelaySignIns.headersFor` gives the app's own
  player and TV views the sign-in, for that origin only.
* Sign-in: `AppSignInRequest` (`core/net/app_sign_in.dart`) opens `/relay/app-login` in the system browser;
  `appSignInPage` seals the proxy's session cookies (allow-list `_sessionCookie`) for the app's key. The relay still
  authenticates nobody and stores nothing. Never put a sign-in or the invitation of an internet room into a log, a link,
  a notification or `GameState`, and never write own cryptography (`package:cryptography`).
* The standalone server (`server/`) compiles files of `lib/` with a pubspec of its own: a package that relay code imports
  must stand in `server/pubspec.yaml` too (`test/core/conditional_imports_test.dart`), or only the Docker build fails.

### Encrypted media over the server (#228, experimental)
* Design, threat model and steps: `docs/plans/encrypted-media-relay.md`; follow it or change it first. Only rooms on an
  internet server are ever encrypted (switch `EncryptedRoomSettings`, Settings → Experimentell, read when a room opens); the
  local network stays as it is.
* `noise_psk.dart` is `Noise_NNpsk0_25519_AESGCM_SHA256`, checked against published vectors; never change it.
  `core/net/sealed_channel.dart` runs it between `RelayHost(roomKey:)` and `QuizClient` (key from `RoomKeys`): the hub
  hears of a guest only after the handshake, the shared part of a snapshot is encrypted once per broadcast
  (`SharedSeal`), and nothing falls back to plain text except a refusal. `test/backend/sealed_relay_test.dart` and
  `sealed_media_test.dart` record everything that passes the relay; extend them with every new way of a message.
* `StreamingAead` is Google Tink's AES-GCM-HKDF streaming format, never change it (`test/fixtures/crypto/tink_streaming.py`
  compares both directions with Tink). `MediaVault` holds a main key that never leaves the host or app; devices get a
  `BlockGrant` per file, only when they may see it, and never through anything the server can read.
* Keys travel between devices as `SessionCode` (QR code read by Quizmo from a pasted or chosen picture,
  `presentation/room_code/`), never in a link: a browser hands everything behind `#` on to the page of a sign-in. A TV shows
  its own code and gets the key sealed (`screen_handover.dart`). Never log, print or store a key in a game file.
* Block store: `backend/room_blocks.dart` (limits, one answer for everything that is not there, blocks go with the room),
  filled by the host over `/relay/blocks` (`BlockUploader`). `MemeBlocks` uploads what the party shows next, each picture
  once, and names the grants for a view (`memesInView`, the same rule as `MemeState.mayStream` / `mayShowOnTv`; a test
  compares them); they travel as `MediaGrantsMessage`. `/api/media` of such a room is sealed (`core/net/sealed_media.dart`).
* **Fixed sets:** `tool/import_meme_store.dart` writes encrypted blocks and the key file on the operator's machine; the server
  serves single blocks (`backend/fixed_blocks.dart`, `/blocks/<id>` and inside a room) and learns nothing about them. In a
  room on the same server `MemeBlocks` only hands out grants, nothing is uploaded. The `LibraryKey` lives in the secure storage
  of installed apps (`presentation/memes/server_library/`, conditional export): **nothing that reads it may be reachable from
  the web app** (`test/core/web_app_contents_test.dart`), and it never goes into a log, an export, a sync or the server.

### Names and team policy
* Player and team names go through `cleanDisplayName` / `displayNameProblem` (`core/models/display_name.dart`, pure
  Dart): controls, direction marks and invisible characters are removed, white space collapsed, at most 40 visible
  characters (grapheme clusters), extremely wide characters (e.g. U+FDFD) rejected. Server and engine use the same check.
* `GameState.allowTeamRename` / `allowTeamCreation` (host settings, `SetTeamPolicyEvent`, default on, shown in the shared
  players panel) decide what players may do; the host may always. `GameState.teamRenameBlock` is the only rule for player
  renames (off, answers open, at most every `teamRenameInterval`); the server answers with its error code.
* Every rename, new, removed or merged team is logged in `GameState.rosterLog` (host-only, `RosterChange`); the final
  protocol lists it under "Teams und Namen" and report and protocol use the final names everywhere.
* The host manages teams and players in the shared players panel (`TeamAdminList`, `team_admin.dart`):
  `CreateTeamEvent`, `AdminRenameTeamEvent`, `RecolorTeamEvent`, `RenamePlayerEvent` at any time, `RemoveTeamEvent` and
  `MergeTeamsEvent` only between questions (no pick or poker betting waiting). `QuizEngineBloc._withoutTeam` is the one
  place that drops a team: members move, points/chips go with the team (merged or dropped, `ScoreState.withoutTeam`),
  poker eliminations, Jeopardy turn and joker uses (a merge keeps the higher use) stay consistent and recoverable.
* "Teams auslosen" (#166): `drawTeams` (`core/engine/team_draw.dart`, sizes differ by one at most, snake draft by
  `lobbyTotals` when balanced), previewed in `TeamDrawDialog`, taken with one `DrawTeamsEvent` (one undo step; removed
  teams are logged one by one so the protocol keeps their names).
* "Rückgängig" (`UndoRosterChangeEvent`) takes back the host's last roster change, kept in memory by `_logRoster`, as
  long as `QuizEngineBloc.undoableRosterChange` allows it (no later roster change, question start, scoring or
  correction). It restores teams, memberships, names, scores, poker, Jeopardy and joker state, keeps connections and
  players who joined meanwhile, and removes the entry from the roster log. It takes back only what the change did
  (`RosterChangeKind`): stakes placed and teams founded since stay.
* Whatever takes a missing participant away (kick, merge, move to another team) calls `_closeWhenNobodyIsMissing`.
* A reset (`_onResetGame`) keeps the host's session settings, the lobby totals and the muted players; a new host setting
  has to be kept there as well.

### Drafts
* Input that is not sent yet (`AnswerDraft`) is reported by the players (`DraftMessage`, at most every 300 ms) and kept
  by the engine outside `GameState`, only the last one per player. When the answers close (expiry, end or reveal by the
  host) the engine locks the round, waits `draftGrace` for drafts under way and counts the last draft of every team (or
  player) without a sent answer, ordered and bounded by host timestamps, never by arrival
  (`RoundState.adoptedPlayerIds`, no time bonus). Every new question kind states `supportsDrafts` / `acceptsDraft`.
* Team mates see each other's drafts live (`TeamInputsView`): the hub sends `TeamDraftsMessage` (bundled, long text cut
  off) only to connected members of the same team while that team may answer, and `PlayerAnswers.drafts` with each
  snapshot. Never put drafts into `GameState`, the server log or anything other teams or TVs receive.

### Reactions and chat (#106, #112)
* Both live outside `GameState` in `SocialFeed` (`core/engine/social_feed.dart`, owned by the engine): reactions are
  anonymous (`Reaction`, fixed emojis), the chat keeps the last 100 messages in memory (`ChatEntry`, plain text through
  `cleanChatText`, at most 200 characters). Only `http(s)`/`www.` addresses become links (`chatRuns`,
  `core/models/chat_links.dart`); they open after `confirmChatLink` shows the full address, never on the TV. Every limit is enforced there (per-player throttles, global reaction rate);
  the hub answers refusals with `SocialRefusal` codes, which the client keeps apart from session errors.
* Host settings are in `GameState` (`reactionPolicy`, `chatEnabled`, `chatOnTv`, host-only `mutedPlayerIds`).
  `GameState.chatOpen` / `reactionsOpen` are the one rule for server and players: the chat is closed while players are
  busy (`playersBusy`: answers or buzzer open, poker betting, pending Jeopardy pick or Daily Double wager). Nothing is
  queued while closed. The host controls both in the shared players section (`SocialHostControls`).
* Team chat (#189): one channel per team in `SocialFeed` (`teamChat`, same limits), open while questions run, in team
  games only (`GameState.teamChatOf` is the one rule; host switch `GameState.teamChat`). It travels as `TeamChatMessage`
  to connected members of that team only, never to TVs, other teams, the host's panel, log or report; players post with
  the separate `TeamChatPostMessage` so an older host refuses it instead of showing it to everybody. The player's
  channel and text never switch by themselves.
* Hub: `ReactionsMessage` (bundled every 300 ms) to TVs and players (#131; players show them through
  `PlayerReactionLayer` in `PlayerGameColumn`: a narrow strip at the right edge, `IgnorePointer`, a counter with reduced
  motion, off per device in `ReactionSettings`), `ChatMessage` (whole history) to players and, with
  `chatOnTv`, to TVs; the relay uses the same hub. Players show `SocialBar` in `PlayerGameColumn` (chat off by default
  per device, `ChatSettings`, which also stores the list height, #134); TVs show `ReactionOverlay` and `TvChatCorner`. The preview feeds the same widgets from
  the engine's streams.

### Join requests
* With "Neue Teilnehmer bestätigen" every waiting request pops up for the host in `AdmissionRequestDialog`, opened by
  `AdmissionRequestHost` (inside `JeopardyPickConfirmation`, so dashboard and preview share it) whether or not the
  session access section is visible. Several requests share one dialog ("Alle zulassen"); a closed dialog leaves a
  floating counter. Decisions still go through `SessionAccess.decide`; `Admission` carries the requested team.

### Autopilot (#103)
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

### Self-paced mode (#113)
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

### Grading by the host
* Answers the host judges (manual free text, verbal rounds) are graded together in `GradingDialog`. `GradingHost` opens it
  once per round when the answers are closed (`RoundStatus.locked`), shared by dashboard and preview. The choices stay in
  the host's UI until `ConfirmGradesEvent` books all verdicts and reveals (or opens the steal round) in one state.
  Verdicts never reach guests before the reveal.

### Jokers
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

### Hints
* `Question.hints` (`QuestionHint`, schema 13: text, media, `cost` in points) belong to every question kind and
  format. The host shows them in order (`ShowHintEvent`) and may take back the last one (`TakeBackHintEvent`)
  while the round is open or locked, never during poker betting. `RoundState.hintTimesMicros` holds the host
  instants; its length is the number of shown hints.
* Scoring: `applyHintDeduction` lowers only positive points, never below 0, by `RoundState.hintDeductionAt` of the
  answer's (buzzer press') host timestamp. Penalties stay with the `ScoringRule`. Poker ignores the cost
  (`GameState.hintsCostPoints`). A steal round keeps the shown hints.
* Guests receive the number and cost of all hints, but text and media only of the shown ones
  (`Question.forWire(visibleHints:)`); `serveMedia` serves only media of shown hints.
* Matching: right items with the same label are interchangeable (`MatchingQuestion._rightKey`), in accuracy and in
  `uniquenessKey`.

### Media preloading
* In the lobby players (unless switched off in their settings, `MediaPreloadSettings`) and TVs download every upload
  of the quiz **encrypted** (`MediaPreloader`, ChaCha20 in `core/net/chacha20.dart`). The host offers them once per
  connection (`MediaPreloadMessage`) under random handles at `/api/media/<handle>` (`MediaPreloadRegistry`, one random
  key per upload, created per session); the plain route keeps serving only visible media.
* Keys travel with the snapshot (`GameSnapshotMessage.mediaKeys`) only for media guests may see now
  (`visibleGuestMedia`, the same rule as `serveMedia`); never send a key earlier. The client checks the SHA-256 asset ID
  after decrypting; `SessionMediaCache` asks the preloader before it downloads.
* Devices report their progress (`MediaPreloadReport`, at most once a second) to `engine.mediaPreloadStatuses`; the
  host sees it in the start panel (`MediaPreloadStatusView`). YouTube and maps cannot be preloaded and count as online.

### Media playback
* `MediaPlayback` (`presentation/common/media_playback.dart`) states what a view may do: the TV plays `automatic`, player
  devices and the host's device only `onDemand` (never by themselves, whatever the host pressed), `stopped` media stand
  still but may be started, `paused` (host command, buzzer) locks playback on every device. Always derive it with
  `MediaPlayback.onTv` / `onDevice`; the commands also serve slides, and the pause ends with the next question or slide.
* After the reveal only the solution media are on screen when there are some (`visibleQuestionMedia` in
  `common/reveal_media.dart`); the hidden side is removed, so question and solution audio never play together.
  Media of shown hints belong to the question side (players hide them after the reveal, the TV drops hints).
  `RevealMediaToggle` switches back: on the host it sends `ShowRevealMediaEvent` and the TV follows
  `RoundState.showsQuestionMedia`, players switch locally (`LocalRevealMedia`). Every new question starts again.
* Audio, MP4 and YouTube share one control row: `MediaTimeline` (times only, never a title) and on the TV
  `MediaVolumeControl` (`MediaVolume`, stored on the TV). A jump on the host (`MediaSeekReporter` around the live
  round) becomes `SeekTvMediaEvent` → `GameState.tvMediaSeek`, which the TV follows (`MediaSeekCommand`,
  `FollowsHostSeek`); jumps of players stay on their device.
* Audio and video may start at `startSeconds` (#172, schema 30, `MediaAttachment.withStart`); `playbackLimitSeconds` counts
  from there. A hard limit cuts the audio to that part (its timeline shows the part), everything else shows the whole
  length with a mark (`MediaTimeline.start`). Restarts go back to the start, never to 0; a start beyond the end plays
  from the beginning. Bulk editing never sets it.
* A TV whose browser refuses to start sound reports it (`MediaBlockedReport` → `QuizEngineBloc.mediaScreens`).

### Media size
* `QuestionMediaView` shows media as large as the space allows. In scrolling pages: full width, at most `maxMediaHeight`
  (default 60 % of the screen); with `fill` (TV) media share the bounded space of the parent, without scrolling.
  On the TV pictures (with zoom), MP4 videos and maps have a corner button that shows them on almost the whole screen
  (`_Enlargeable`, moved with a `GlobalKey` so a video keeps running); never replace it by a dialog with a new player.
  Enlarged pictures can be zoomed and moved (`InteractiveViewer`, buttons, + / − / 0); the zoom resets on closing. Every picture, video and map gets a bounded box whose height is reserved from `MediaAsset.aspectRatio`
  (read from the bytes, sent with references in `forWire`, never stored in quiz files) while it loads.
* On the TV media are always the first child of the row in `_QuestionStage`, so a video keeps running when the layout
  changes; answers stand next to them and scale down instead of scrolling.

### Interstitial slides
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

### Knock-out format (#102, schema 21)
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

### Biggest Snowflake format
* `SnowflakeFormat` (quiz schema 10) stores **no solutions**: the rarest answer of a round wins. `scoring` is `winnerOnly` (only the rarest answer scores) or `graded` (the share falls linearly with every step of more common answers; the most common one earns nothing). The shares come from `snowflakeShares` in `scoring_rules.dart`: equally rare answers share a step, and when at least two participants answer and all agree nobody scores.
* Only kinds with a finite, deterministic answer set can be played. A kind opts in through `Question.supportsUniqueness` / `Question.uniquenessKey` (multiple choice, true/false, ordering, matching); format code never names concrete kinds. A new kind with such an answer set overrides both.
* Questions of a snowflake quiz have no solution: `Quiz.validationErrors()` rejects stored solutions and unsupported kinds, the importer and the editor strip solutions with `Question.withoutSolution()`, and a solution-less question is only valid in this format (`structureErrors` vs. `solutionErrors`).
* The points are the question's own `ScoringRule` multiplied by the share. Answers are compared per player, also in team mode.
* `GameState.snowflake` carries the rule; every `RoundState` of the session is stamped with it, and `RoundState.accuracyFor` / `snowflakeGroups` derive shares from the submitted answers. Guest snapshots withhold all answers until the reveal (`hiddenAnswerCount` keeps the count), so nobody can copy the minority. Views show `SnowflakeResultView` instead of a solution.

### Handover in the LAN (#176)
* An app offers a quiz or meme sets (`sendQuizToDevice`, `sendMemeSetsToDevice`) through a small server of its own
  (`backend/handover/`, port 8091, web app plus `/api/handover/<token>/…`), never through the relay. `HandoverSession`
  (`core/handover/`, pure) holds the rules: one random token, one receiver, both sides confirm, ten minutes, dead
  afterwards; a wrong token is a plain 404. The file is exactly what an export writes, kept in a temporary file, sent in
  ranges and checked against its SHA-256 before the normal importers see it (`HandoverReceivePage`).
* The link (`?view=handover&handover=<token>`) opens the web app; on Android that page opens the installed app through
  `quizmo://handover?link=…` (`app_links.dart`, `MainActivity`). `parseHandoverLink` only accepts private addresses.

### Whole library: sync and file (#222, #223, #224)
* `core/library/` (pure): `LibraryDocument` holds quizzes, meme sets with the counts of their templates, the pool with its
  statistics and the running clean up, media only as a list; `LibraryContainer` is the exported `*.quizmo-library` (document
  with SHA-256, then every medium one after the other; no ZIP, it may be larger than 4 GB). It has its own `version` plus the
  quiz `schemaVersion`; newer ones ask for an update, damaged ones import nothing.
* Rules only in `library_sync.dart`: one way, **nothing the receiver alone has is ever removed** (also no picture of a set),
  deletions never travel. `overwrite` (default): the sender counts. `merge`: every `SyncDifference` needs an answer first
  (`applyLibrarySync` throws without one); equal things and things on one device only are never asked about. A new kind of
  content needs its difference, its side-by-side view in `_DifferenceCard` and tests for both modes and a repeated sync.
* Counts (templates, question statistics, uses) are kept per device id (`SyncDevice`, `sentFrom` / `receivedOn`) and merged by
  the larger value, never added. Files exported for other purposes join them (`QuestionPool.withJoinedCounts`).
* `LibrarySyncService` (`presentation/library_sync/`) puts missing media aside in batches, checks each against its id, plans
  again with the library as it is then, saves index by index (quizzes in one write, `QuizRepository.saveAll`) and takes
  everything back when one save fails. Replaced quizzes go into the version history first.
* From app to app through the handover (`HandoverKind.library`: the document as the file, then
  `/api/handover/<token>/media/<id>` for what is missing); browsers only use the file, up to `libraryBrowserLimit`.

### Own pictures (#167)
* `AvatarSettings` (per device, `encodeAvatar`: 256 × 256 JPEG drawn anew, at most 40 KB, no metadata) goes to every host
  that says it takes pictures (`JoinAcceptedMessage.avatars`, `AdmissionPendingMessage.avatars`) as one `AvatarMessage`.
  The host keeps them in `engine.avatars` (`PlayerAvatars`, memory only: never log, report or recovery; refuses EXIF and
  anything too large) and hands them to the next quiz of the lobby. Snapshots carry `Player.avatarId` only; the bytes come
  from the media route while the player is in the game. Host: `RemovePlayerAvatarEvent` (for the whole lobby),
  `SetAvatarPolicyEvent` (`GameState.allowAvatars`).
* Views put `PlayerAvatar(playerId)` before the name; it finds picture and initials in the `AvatarScope` of
  `PlayerGameColumn`, `TvScreen` and `buildGameSections` and takes no space while nobody has a picture.

### Warm-up (#174)
* `GameState.warmup` (`WarmupState`, `engine_warmup.dart`): a reaction game in the lobby, started by the host in the start
  section, cleared by `_publish` as soon as the quiz starts. The moment of the signal is sent ahead and shown by every
  device's host clock (`WarmupPhaseBuilder`), so no connection is at an advantage; presses are timed on the device
  (`WarmupPressMessage`), never by arrival. A press before the signal or within 100 ms is a false start, one without a
  synchronised clock has no time. Nothing of it reaches report, scores or lobby totals.

### Awards (#165)
* `quizAwards` (`core/data/quiz_awards.dart`) finds at most five `Award`s (sealed, `core/models/award.dart`) in a game of
  at least three questions, in a fixed order; they travel in `GameProtocol.awards`, so only after the end. Every award
  asks the data, never a format or question kind; a new kind that knows "how close" overrides `Question.precisionOf`. A
  Meme-Party has `memeAward` from its public results. Ties name everybody; what everybody has is no award.
* Words and icons are exhaustive in `common/awards_view.dart` (`awardText`, `AwardsList` for players and report,
  `TvAwardsStage` before the standings of `TvFinalStage`). Host setting `GameState.showAwards`.

### Progress chart
* `GameProtocol.progress` (`ProgressSeries`, built in `game_protocol_builder.dart` from `SessionReport.progress`, final
  value incl. corrections) feeds `ScoreProgressChart` on the player final page, the host report (dashboard and
  preview), the TV end stage (alternating with the solution overview, no slider) and `protocolChart` in the PDF (range
  chosen on the final page). Window, gaps, axis and tooltip values are pure Dart (`core/models/score_chart.dart`).

### Ways to the main menu
* Leaving a game always leads to the main menu, never to the recovery page: `RecoveryGate` keeps the saved game and offers it
  there (`SavedGame`, button "Gespeichertes Spiel"); its page opens by itself only at the start of the app and has a "Hauptmenü"
  button, also when the save cannot be read. Before a new game is hosted the saved one is continued or discarded. A lobby
  nobody joined leaves no save (`SessionRecovery.discard`). The back arrow of the host must never be a dead end: without a
  save it asks.
* A player view that is the first page (invitation link, saved session) has no back arrow; it gets `PlayerPage.onHome`.
* Browser code never asks `isUndefined` / `isNull` of `dart:js_interop`: both throw in WebAssembly
  (`test/core/conditional_imports_test.dart`).
* The vote of a creative task is ended by `RevealRoundEvent` only (`RoundState.voting`); `EndRoundEvent` is ignored there.

### Admin view sections
* `DashboardSection.required` marks sections the game cannot run without. The recovery status is optional and hidden by default: saving runs in `SessionRecovery` regardless of the section. `DashboardSectionGrid.forceVisible` still shows it first while a recovered game waits to be resumed or saving fails; never make resuming depend on a hidden section.
* `DashboardLayout.defaultOrder` (not the enum order) is the default position. The live round comes before the session access (phones show one column). It keeps the scoreboard and the corrections side by side in a running game; sections that only exist at times follow them. `dashboard_layout_test.dart` guards this.
