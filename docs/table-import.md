# Importing questions from a table (CSV / Excel)

Quizmo reads questions from a spreadsheet: one row is one question. This page describes **table format version 1**
(the version is part of the template's file name, `…-v1`). The table format is independent of the quiz file format
([quiz file format](quiz-file-format.md)); it does not change the quiz `schemaVersion`.

## Where to find it

* **Question pool** → table icon in the app bar ("Tabelle (CSV/Excel)"): import questions, download the template as
  CSV or Excel file, export the pool as CSV table.
* **Quiz editor** → questions panel → "Aus Tabelle (CSV/Excel)" (standard, Pokerchips, knock-out and Biggest
  Snowflake quizzes). The imported questions are one undo step.

The assistant has three parts: the file (encoding, separator, header row), the column assignment and the preview.
Recognised columns are assigned automatically (German and English names) and every assignment can be changed. The
preview lists every row with its state (valid, error, duplicate) and all its errors. Only valid rows are imported;
faulty rows never block the others. Nothing is stored before "import" is pressed, and leaving the assistant leaves
pool and quiz untouched.

## Files

| | |
|---|---|
| Excel | `.xlsx` workbooks. Only the first sheet is read (the assistant says so when there are more). Old `.xls` files and password-protected workbooks are refused with a hint. |
| CSV | Separator semicolon (German Excel), comma, tab or vertical bar; detected from the file, changeable in the assistant. A first line `sep=;` is honoured. |
| Encoding | UTF-8 with or without byte order mark, UTF-16 with mark. A file that is not UTF-8 is read as Windows-1252 (what Excel writes as plain "CSV") **only if it is plausible** Windows-1252; the assistant then shows a notice to check the umlauts. Anything else is refused with a request to save as "CSV UTF-8" – Quizmo never shows garbled characters as if they were fine. |
| Quoting | RFC 4180: fields in double quotes may contain the separator, line breaks and doubled quotes (`""`). A quote that is never closed, or text after a closing quote, is an error of that row. |
| Limits | 20,000 rows, 200 columns. |

Empty rows are skipped and counted. A row with content beyond the header's width is an error (usually an unquoted
separator in a text).

## Columns

The template has these columns. Names are matched without regard to case, umlaut spelling and punctuation.

| Column (German / English) | Meaning | Empty cell |
|---|---|---|
| Typ / Type | Kind of question, see below. Without a type column, one type can be chosen for all rows. | error |
| Frage / Question | Question text (plain text). | error |
| Antwort A … F / Answer A … F | Depends on the type. | – |
| Lösung / Solution | Depends on the type. | error |
| Zeitlimit (Sekunden) / Time limit (seconds) | Whole seconds, 0 … 86400; `0` = no time limit. | 30 s |
| Punkte / Points | Whole points for a correct answer, 0 … 1,000,000 (fixed points). | 10 |
| Kategorie / Category | Category of the question. | none |
| Tags | Separated by comma, semicolon or line break. Pool only. | none |
| Schwierigkeit / Difficulty | `einfach`/`leicht`/`easy`, `mittel`/`medium`, `schwer`/`schwierig`/`hard`. Pool only. | none |
| Admin-Notiz / Admin note | Note for the host (plain text). | none |

An empty cell means the model's default; a cell that is filled but cannot be understood is always an error, never a
default. Tags and difficulty exist only on pool entries: when importing into a quiz they are not taken over, and
every affected row says so. Columns that are not assigned are listed and not imported.

Question text and admin note are Markdown fields in Quizmo. Table cells are plain text, so they are escaped on import
(`*not bold*` stays literally `*not bold*`).

### Types

| Type (German / English) | Answer A … F | Solution |
|---|---|---|
| Multiple Choice / Multiple choice | 2 – 6 options | Letter of the correct option (`B`) or the exact text of one option. Several letters (`A, C`) make it a multiple-answer question. |
| Mehrfachauswahl / Multiple select | 2 – 6 options | One or more letters; always a multiple-answer question. |
| Wahr/Falsch / True/False | must be empty | `wahr`, `falsch`, `richtig`, `ja`, `nein`, `true`, `false`, `yes`, `no`, or an Excel boolean |
| Kurzantwort / Short answer | further spellings that count as correct | the accepted answer |
| Schätzfrage / Estimate | A = unit; B and C = accepted range (from, to; both or none); D – F must be empty | the target number |
| Sortieren / Ordering | 2 – 6 items | the correct order as letters, every filled answer exactly once (`C, A, B`) |

Letters may be separated by space, comma, semicolon, slash, bar, `>`, `+` or `&`. Options keep their column: a gap
(A, B, D filled) is allowed, a solution letter pointing at an empty column is an error.

Every other type (buzzer, matching, place on the map, spot on picture, creative task) is refused with a clear
message: a table has no place for their content. Use the quiz file or pool file for those.

### What is never guessed

* **Solutions.** A solution that is the text of several options, or that can be read both as a letter and as the text
  of another option, is an error. So is anything that is neither.
* **Numbers.** `1500`, `1,5`, `1.5`, `1.234,56`, `1,234.56`, `1.234.567` and `1 500` are read. `1.500` and `1,500`
  can mean one and a half or fifteen hundred and are an error (write `1500` or `1,5`). Number cells of a workbook are
  exact and never ambiguous.
* **Dates.** A workbook cell formatted as date or time is an error (Excel turns entries like `1.3` into dates); so is
  a cell with a formula error (`#DIV/0!`).
* **Unknown words** in type, difficulty or true/false.

Finally every row is checked by the same validation a quiz uses, so an imported question is always playable.

### Duplicates

A row whose content equals a question already in the pool (or quiz), or an earlier row of the same file, is marked as
duplicate and skipped unless "Duplikate trotzdem importieren" is ticked.

### Biggest Snowflake

Only multiple choice, multiple select, true/false and ordering can be played there; other types are errors. Snowflake
questions have no solution, so the solution is checked but not stored, and the row says so.

## Export and formula protection

The pool can be exported as CSV in the same format (UTF-8 with byte order mark; German app: semicolons and decimal
commas, English app: commas and decimal points). Before saving, a dialog lists

* questions that do not fit into the table and are left out (other types, no solution, more than six options or
  items, more than seven accepted answers), and
* details an exported question loses because the table has no column for them (media, hints, speed bonus, points for
  wrong answers, typo tolerance, manual grading, time format, formatting of the text, …).

The lossless export stays the pool file (`.quizmo-pool.json`).

Cells that a spreadsheet would run as a formula (starting with `=`, `+`, `-`, `@`, tab or carriage return) are
written with a leading apostrophe (`'=1+1`), except plain signed numbers such as `-5`. The import removes exactly
this apostrophe again, so an exported table comes back unchanged. The downloadable templates are written the same
way.
