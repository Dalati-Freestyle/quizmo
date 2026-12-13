# Quality check

The quality check looks at the **content** of a quiz before it is played: solutions, answer options, time limits,
media and the rules of the quiz format. It complements the tech check
([hosting guide](hosting-guide.md#tech-check-before-the-game)), which looks at connections, devices and the
integrity of media bytes, and the preview, which lets you play the quiz alone.

## Where to find it

* **Editor:** the "Check quality" button (clipboard icon) in the app bar checks the quiz as it is on screen, saved or
  not. The result appears as a panel above the questions. Every entry leads to the affected place: a question opens
  in the question editor, a setting is scrolled into view and gets the keyboard focus. The panel shows the quiz as
  it was when the check ran and says when the quiz changed since; "Check again" runs it on the current state.
  Checking never saves, changes or discards anything.
* **Start of a hosted game:** choosing "Host this quiz" runs the check first. A quiz without findings starts at
  once. With warnings a dialog lists them and "Start anyway" confirms them. With blocking errors there is no way to
  start; "Fix in the editor" (or any entry of the list) opens the editor at the affected place.

## Errors and warnings

| Severity | Meaning | Source |
|----------|---------|--------|
| Error (blocking) | The quiz cannot be played like this. The start is refused. | Everything the model validation reports (`Quiz.validationIssues`, the same rules that guard saving and importing), plus a quiz that has nothing to play. |
| Note (warning) | Worth a look, but the game runs. The host confirms it before the start. | The rules below. |

Every finding carries an explanation and the part of the quiz it concerns (`QuizPart`: details, format rules, teams,
the question list, one question, slides, jokers, design).

## Blocking errors

All messages of the existing validation block, among them:

* missing or invalid solutions of every kind (no correct option, no text answer, an order or matching that does not
  cover every item, no target value, no target place, no target area, no true/false choice),
* a question without a prompt, a negative time limit, a speed bonus without a time limit,
* uploaded media whose file is missing in the quiz (question, solution, hint, slide, logo), wrong media types, more
  than ten media per question,
* invalid format rules (poker chips and stakes, lives, the Jeopardy board, the settings and sets of a Meme-Party,
  kinds and stored solutions in Biggest Snowflake), jokers the format cannot play, broken slides.

Beyond the validation only two rules block, because then nothing can be played:

* Standard, Pokerchips, Biggest Snowflake and Knock-out: the quiz has no questions.
* Jeopardy: no question sits on the board.

## Warnings for every question

| Rule | Reported when |
|------|---------------|
| Time limit too short | A **hard** time limit is below the minimum of the kind (table below). Soft limits and "no time limit" are never reported. |
| Time limit too long | A hard time limit is above 30 minutes (most likely a typing mistake). |
| Audio longer than the question | A question audio with a hard playback limit may play longer than the hard time limit. |
| Reveal longer than the question | The step by step picture reveal has its own duration that exceeds the hard time limit, so the picture never becomes fully visible. |
| Same question twice | The prompt (ignoring case, blanks and Markdown) equals that of an earlier question. |

## Rules per question kind

| Kind | Minimum hard time limit | Warnings |
|------|------------------------|----------|
| Multiple choice | 5 s | Two options read the same (ignoring case and blanks). With several answers allowed: every option is marked correct. |
| True / false | 5 s | None beyond the common rules; the validation covers the solution. |
| Buzzer | 5 s | Neither an expected answer nor host notes are stored, so the host judges without a solution at hand. |
| Short answer | 10 s | The same text answer is entered twice. With automatic grading: the typo tolerance is at least as large as a solution is long (e.g. tolerance 1 for the answer "7"), so wrong inputs count as correct. |
| Estimation | 10 s | "Tolerance only" with equal lower and upper bound: only the exact value scores. |
| Ordering | 10 s, at least 2 s per item | Two items read the same, so the order is ambiguous. |
| Matching | 10 s, at least 3 s per pair | Two left terms read the same. Equal right terms are interchangeable and not reported. |
| Place on a map | 15 s | Full points only at a distance of 0 km. |
| Spot on a picture | 10 s | A target area covers 90 % of the picture or more. Every area is narrower or lower than 3 % of the picture and near misses earn no partial points. |
| Creative task | 60 s | None beyond the common rules; there is no stored solution. |

Solution rules do not apply in Biggest Snowflake, which is played without solutions.

## Rules per quiz format

| Format | Blocking | Warnings |
|--------|----------|----------|
| Standard | No questions. | None. |
| Jeopardy | No question on the board (plus the board validation). | A question that is not on the board and therefore never played. |
| Pokerchips | No questions. | The minimum stake equals the starting chips: everybody is all-in on the first question. |
| Biggest Snowflake | No questions (kinds and stored solutions are validation errors). | None. |
| Knock-out | No questions. | More lives than questions: nobody can be knocked out. |
| Meme-Party | The validation of its settings (at least one set, rounds, times). It has no questions. | Less than 30 s to caption or less than 5 s per rating (0 = no limit is fine). When the meme library of the device is known: a set that is not on this device (nor on its server), a set without templates, fewer templates than rounds. |

## Other settings

| Part | Warnings |
|------|----------|
| Teams | Two predefined teams with the same name. |
| Slides | Only some questions have a slide for their category (`Quiz.hasPartialCategorySlides`). |
| Jokers | "Reduce options" without any question it can reduce; "Extra time" without any question with a time limit. |
| Design | Accent colour too close to the background; team colours that are hard to see on the chosen background (`QuizDesign.warnings`). |

## What the check does not do

* It does not contact YouTube, map servers or any other service, and it does not re-hash media bytes. Online media
  and the integrity of uploads are reported by the tech check.
* It does not judge whether a solution is factually right.
* It never changes the quiz and needs no new data in quiz files.

## For developers

The rules are pure Dart in `lib/core/engine/quiz_quality.dart` (`checkQuizQuality`), the views in
`lib/presentation/quizmaster/quality_check_view.dart`. The rules sit in exhaustive switches over the sealed
`Question`, `QuizFormat`, `Joker`, `MediaAttachment` and `DesignWarning` hierarchies, so a new kind or format does
not compile until it decides what is checked for it. Update this document and
`test/core/engine/quiz_quality_test.dart` with every rule.
