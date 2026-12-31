# Library, storage and exchange between devices

Where quizzes, pool, history and media are stored, and how they get to another device or editor. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Local storage and imports (#125)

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

## Undo, versions and trash (#108)

* `QuizEditorCubit` keeps an undo/redo stack of drafts (every `_replaceDraft`; typing in one field within 1.2 s is
  one step; Ctrl+Z / Ctrl+Y / Ctrl+Shift+Z and buttons). Every save adds a version to `QuizHistory`
  (`core/data/quiz_history.dart`, own store `quiz-history/` / IndexedDB `quizmo-quiz-history`): the last 20 per quiz,
  each with `VersionChanges` (questions changed/added/removed, settings). Media bytes are stored once per SHA-256 id
  and shared by all versions and the trash. Restoring a version saves it as a new one; the history is never cut.
* Deleting a quiz moves it to the trash first (`QuizLibraryCubit.delete`, `restoreTrashed`, `purgeTrash`); a restored
  quiz whose id is taken gets a new one. `historyFor` uses an in-memory history for in-memory libraries (tests).

## Question pool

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

## Question statistics (#104)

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

## Editing together (#93)

* Local first: the owner's editor shares the open quiz ("Gemeinsam bearbeiten", `CollabOwner`). The app serves it in
  the LAN (`backend/collab/collab_server_io.dart`, port 8090, web editor + socket + media ranges), the browser opens a
  room on its own internet relay (`CollabRelay`); the link (`?view=collab&collab=<token>`) ends with the session when
  the owner stops or leaves the editor. Collaborators open the normal `QuizEditorPage` in the browser
  (`CollabEditorPage`, deferred) with every right except ending the session; the owner's app saves (valid states
  right away, one version when sharing ends).
* `core/collab/`: `CollabSession` (authoritative quiz, locks per question with a 2-minute grace after a disconnect,
  once-only change ids), `CollabOp` (`diffQuiz` / `applyOp`: replace, insert, remove, reorder, settings with the
  `settingsHash` they started from), `CollabHub` (token, frames, chunked uploads, media), `CollabClient` (resends
  unconfirmed changes, holds back states while own changes are under way; the `ack` names the revision with the
  change, because the state follows 60 ms later and an older one must not undo what was just typed, #244). A question
  opened in the editor is locked (`QuizEditorCubit.beginQuestionEdit`); refusals are shown, never silently
  overwritten. Quiz files are unchanged.
  Simultaneous typing in the same field (CRDT) is not implemented.

## Handover in the LAN (#176)

* An app offers a quiz or meme sets (`sendQuizToDevice`, `sendMemeSetsToDevice`) through a small server of its own
  (`backend/handover/`, port 8091, web app plus `/api/handover/<token>/…`), never through the relay. `HandoverSession`
  (`core/handover/`, pure) holds the rules: one random token, one receiver, both sides confirm, ten minutes, dead
  afterwards; a wrong token is a plain 404. The file is exactly what an export writes, kept in a temporary file, sent in
  ranges and checked against its SHA-256 before the normal importers see it (`HandoverReceivePage`).
* The link (`?view=handover&handover=<token>`) opens the web app; on Android that page opens the installed app through
  `quizmo://handover?link=…` (`app_links.dart`, `MainActivity`). `parseHandoverLink` only accepts private addresses.

## Whole library: sync and file (#222, #223, #224)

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
