# Question kinds

Everything about a question itself: adding a kind, what every kind must support, Markdown, map, picture and creative questions, hints. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Adding a New Question Type

1. Add the domain model as a new `final class` of the sealed `Question` in `lib/core/models/question.dart` (hand written `toJson`, a tag in `Question.fromJson`, `redacted()` for the solution).
2. Update the `QuizEngineBloc` state handler to process answers/scoring for this question type.
3. Add a dedicated widget inside `lib/presentation/player/questions/` that accepts this specific question model.
4. Add a dedicated renderer in `lib/presentation/quizmaster/` if special host controls are needed.

## Questions are format independent (Jeopardy and future formats)

A *quiz format* (`QuizFormat` in `lib/core/models/quiz_format.dart`: `StandardFormat`, `JeopardyFormat`, `PokerFormat`, `SnowflakeFormat`, `KnockoutFormat`) only decides **how the question bank is presented and played**. It never owns question content.

* **Every question kind must work in every format** (the Meme-Party plays no questions at all, see [meme-party.md](meme-party.md); the one exception is Biggest Snowflake, which needs a finite answer set; it asks the question through `Question.supportsUniqueness` instead of naming kinds). A Jeopardy cell references a `Question` by id and may hold *any* subtype — multiple choice, buzzer and every kind added later. Format code (`jeopardy.dart`, the Jeopardy parts of `QuizEngineBloc`, `JeopardyBoardView`, the editor board panel) must **never** `switch` on or special-case a concrete question type. Behaviour that differs per kind belongs to the `Question` hierarchy or to the existing exhaustive switches (round monitor, TV stage, player view).
* **Everything that hangs on a question belongs on `Question`, not on a format.** Future attachments such as audio, video or images (question *and* solution side) are fields of the `Question` base class, are serialized in `Question.toJson` / `baseJson` and must be redacted in `Question.redacted()` until the reveal. Because they sit on the question, every format gets them for free; do not add per-format media fields.
* **Formats only override what is format specific.** On a board the points come from the *row* (or the Daily Double wager) and replace the question's own `ScoringRule` (`QuizEngineBloc._ruleFor`); everything else (time limit, solution, buzzer fairness, clock sync) stays the question's business.
* A new question kind must be added to `kQuestionTemplates` (`question_editor.dart`) so that it can be created from a board cell,
  and to `convertQuestion` (`question_conversion.dart`, both directions through its neutral essence) so that the kind of
  an existing question can be changed in the editor. A conversion never guesses a solution and lists every loss before
  the editor asks; the change only applies with "Save question".
* Bulk editing (`QuestionBulkEdit`, editor → "Fragen gemeinsam bearbeiten") only touches the framing of a question (time limit, soft/hard, category, scoring, media details, kind specific options), never its text, answers or solution. A new kind decides in the exhaustive switch of `QuestionBulkEdit.apply` which kind specific options it takes.

## Markdown

* Since quiz schema 15 `prompt`, `adminNotes`, hint texts and slide texts are Markdown (`markdown_text.dart`:
  `markdownRuns`, `markdownToPlain`, `escapeMarkdown`). Display them with `QuizMarkdown` (links open only for the host),
  edit them with `MarkdownField`, and use `markdownToPlain` wherever only plain text fits (lists, reports, CSV, PDF,
  notices). Every other field stays plain text, and player input is never Markdown.
* Importers of schema 14 and older escape the four fields, so old quizzes look as before; a recovered game with an
  older quiz escapes its slides too.

## Map questions

* `LocationQuestion` (quiz schema 16): target, optional `targetLabel`, radii `fullPointsKm` / `zeroPointsKm` (linear in
  between, great-circle distance from `core/engine/geo.dart`) and the players' start view. The target and its label are
  part of the solution and redacted. `LocationMap` (flutter_map + OpenStreetMap) is shared by editor, players and the
  result (`LocationResultView`); a tap only sets a marker, the button sends. The place search (`PlaceSearch`,
  Nominatim) runs in the editor only, on an explicit search, with nothing but the search words.

## Picture questions (#99, schema 22)

* `ImagePinQuestion`: the first `ImageAttachment` of `media` is the picture (`picture`); target `areas` (`PinArea`,
  rectangle or ellipse in picture coordinates 0–1) are the solution and redacted; `falloff` gives partial points by
  the distance to the nearest area. Answers are `ImagePinAnswer(x, y)`.
* `Question.stageMedia` is what media areas show (players, TV, host); the picture is left out there because
  `PinPicture` (`common/pin_picture.dart`) shows it with marks and areas. Serving, preloading and redaction keep using
  `media`. Keyboard path: a 5 × 5 grid (`pinSpotLabel`, A1 = top left). Results: `ImagePinResultView`.

## Step by step picture reveal (#100, schema 23)

* `Question.pictureReveal` (`PictureReveal`: mode, duration or the time limit, steps, `deductPoints`) belongs to the
  base class, so every kind and format has it; it uncovers `Question.ownPicture` (the first image of `media`).
* The host computes the hidden stages once (`picture_stages.dart`, package:image, JPEG ≤ 720 px), for the coming
  question ahead of time in the background (`_prepareStages`; on a board for all open ones), and puts them into
  `RoundState.revealStages`; guests get references only. `visibleGuestMedia(game, hostNowMicros:)` serves the
  stages up to one ahead of the current one and the original only after the reveal is over (or the round revealed),
  so the original can never be fetched early. Stages follow the host clock from the answer clock's start
  (`RoundState.revealStageAt`); views read it through `HostClock` (player cubit, TV estimate, engine on the host) in
  `PictureRevealBuilder`, used by `QuestionMediaView(revealRound:)` and `PinPicture`.
* `deductPoints` scales positive points by `RoundState.revealPointShareAt` of the answer's host timestamp (down to a
  quarter), like the hint deduction.

## Creative tasks (#101, schema 24)

* `CreativeQuestion` (`creativeKind` drawing/photo, `judging` host/vote) has no solution; text is always accepted
  instead of a picture (keyboard path). Pictures are uploaded in ≤ 48,000-character pieces (`UploadChunkMessage`,
  frames stay below 64 KB) and stored only in memory for the round on stage (`engine.creativeUploads`, PNG/JPEG,
  ≤ 600 KB, never logged, not in report or recovery); a `CreativeAnswer` may only reference its author's upload.
* When the answers close, `_withGallery` builds `RoundState.gallery` (mixed order); guests get it without authors
  and without `votes` until the reveal, and `visibleGuestMedia` serves its pictures from then on. With `vote`
  closing starts the vote (`RoundState.voting`, `CastVoteEvent`, one vote per team or player, never for the own
  entry); the host's reveal ends it and `accuracyFor` gives the share of votes. `host` judging uses the grading
  dialog with a picture preview. Drafts are not supported (only handed in pictures count).

## Hints

* `Question.hints` (`QuestionHint`, schema 13: text, media, `cost` in points) belong to every question kind and
  format. The host shows them in order (`ShowHintEvent`) and may take back the last one (`TakeBackHintEvent`)
  while the round is open or locked, never during poker betting. `RoundState.hintTimesMicros` holds the host
  instants; its length is the number of shown hints.
* The editor sets the deduction of all hints at once ("Punktabzug für jeden Tipp", #246). That is no field of its own: the
  number goes into every `QuestionHint.cost`, new hints start with it, and the field is empty while the hints differ.
* Scoring: `applyHintDeduction` lowers only positive points, never below 0, by `RoundState.hintDeductionAt` of the
  answer's (buzzer press') host timestamp. Penalties stay with the `ScoringRule`. Poker ignores the cost
  (`GameState.hintsCostPoints`). A steal round keeps the shown hints.
* Guests receive the number and cost of all hints, but text and media only of the shown ones
  (`Question.forWire(visibleHints:)`); `serveMedia` serves only media of shown hints.
* Matching: right items with the same label are interchangeable (`MatchingQuestion._rightKey`), in accuracy and in
  `uniquenessKey`.
