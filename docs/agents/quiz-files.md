# Quiz model, files and imports

The quiz aggregate, its schema versions, the quality check and the table import. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Adding/Editing a Quiz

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

## Quiz file versions and compatibility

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

## Quality check (#5)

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

## Table import (CSV / Excel, #105)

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
