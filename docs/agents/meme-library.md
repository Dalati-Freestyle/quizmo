# Meme templates, library, creator and export

Templates and their boxes and crops, the meme library, clean up, the meme creator and saving memes. The game: [meme-party.md](meme-party.md). Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Meme templates and library (#116)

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
* Large exports in the apps are written into a temporary file and saved with `saveFileFromPath`
  (`common/save_file_path.dart`; Android copies the file as a stream in its own save dialog, #210); never hand a
  whole meme archive to `saveFile` outside the browser.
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
* **Sets in step with the own server:** a set is here *and* on the server, and somebody may turn on "Mit Server abgleichen"
  for it (set card, or when hosting a set whose version differs). Rules in `core/data/meme_set_sync.dart` (pure): a three-way
  comparison with the last common state (`MemeSyncBase`, small store `meme-sync/`), so never decide from a difference alone.
  New and changed templates travel both ways, the server wins where both changed one; a template **removed here is a
  question**, never deleted on the server by itself. `MemeSetSync` (`presentation/memes/meme_set_sync.dart`, apps only) does
  the work in the background: started in `app.dart`, again when the catalog or the library changes or the app comes back,
  paused while this device hosts. Pictures go over connections that cost nothing (`isMetered`), otherwise the person is
  asked with their number. Without a write token own templates stay and are counted (`unsent`). A set with the same name but
  another id can be linked (`MemeLibrary.relinkSet`, quizzes follow). Every list says where a set lies (`memeSetPlace`).
  `MemeLibraryAccess.update` runs one change after the other; never save the library around it.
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
