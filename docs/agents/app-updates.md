# App updates and patch notes in the app

How installed apps find updates and show the patch notes. Writing patch notes: `AGENTS.md`, section 6. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## App updates (#85–#88)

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

## Patch notes in the app (#151)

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
