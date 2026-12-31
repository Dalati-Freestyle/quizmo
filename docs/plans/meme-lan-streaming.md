# Plan: Meme pictures from the host in local play (experimental)

Status: proposal for 1.10.0, not started. Tickets: one new ticket (streaming + cache + switches),
one for the host's foreground service, one for restricting the host routes to joined players.

## 1. What the feature is

In a Meme-Party in the LAN, a device that lacks the party's meme sets can join and play **without importing
anything**. The host app sends it exactly the pictures it needs, ahead of time, and the device keeps them in a
disk cache (IndexedDB in browsers) until the party ends.

Main target: **guests on an iPhone** (Safari and every other iOS browser, all WebKit), where importing gigabytes is
impossible. It works the same in Chrome, the Android app and the Windows app.

What a guest without the sets sees:

* The card "Dir fehlen Meme-Sets" disappears when the host streams. The guest is dealt in like everybody else.
* Their template and the next reroll candidates are already on the device when the round starts; a reroll is
  instant. During voting, the next memes are loaded ahead, so every meme is ready when it comes up.
* If a picture is still missing (slow Wi-Fi), the existing placeholder with automatic and manual retry shows, as for
  the server sets of the website (since 1.11.0 encrypted, `encrypted-media-relay.md`).

Out of scope:

* The internet relay never streams (local play only, as decided).
* No re-encoding or scaling of pictures: template ids stay the SHA-256 of the unchanged bytes.
* No streaming for question media (they already have their own preloading).

## 2. Switches (experimental)

New section **Settings → Erweitert → Experimentell**:

| Switch | Where | Default | Effect |
| --- | --- | --- | --- |
| "Meme-Bilder im WLAN streamen" | host device (`MemeStreamingSettings`) | off | Read when the room opens. On: the embedded LAN host serves pictures to joined players and the party deals in devices without the sets. Off: everything as in 1.10.0+188 (download button, ZIP import). |
| "Meme-Bilder zwischenspeichern" | every device, also the web player (`MemePictureCacheSettings`) | on | Only matters while a host streams. On: pictures go into the disk cache. Off: only a small memory cache (64 MB, as for server sets). |

While the host switch is off, none of the new code paths run. The switch is a host setting of the device, not part
of the quiz (no schema change).

## 3. How it works

### 3.1 Host (embedded LAN server only)

* Routes beside the game, below `/api/memes/`:
  * `GET /api/memes/picture/<sha256>?player=<id>&token=<resume token>`: one picture, video or poster, unchanged,
    in ranges of at most `mediaChunkBytes`. Answered only if
    1. the streaming switch was on when the room opened,
    2. the player is joined to this party (resume token checked as on reconnect),
    3. the picture is one this player may have now (see 3.2).
    Everything else is a plain 404.
  * The download route of #209 gets the same player check (closes the gap that anybody on the Wi-Fi could fetch
    whole sets).
* Pictures are read from the host's `MemeStore` file (`FileMediaSource`), never held in memory as a whole.
* Limits: at most 3 parallel picture requests per player, a request that is too much waits (no error).
* Never through `SocketHub` and never in snapshots beyond template ids (wire rule of the Meme-Party stays).

### 3.2 Engine: knowing the pictures in advance

Today a reroll draws its template at the moment of the tap, so nobody can prefetch it. Changes in
`engine_meme.dart` (own part, rules pure Dart, unit tests first):

* **Candidate queue per player** (`MemeState.candidates`, host-only): when a round is prepared, the engine draws the
  player's template plus all reroll candidates for the round in one go (`pickMemeTemplate` / weighted, same
  fairness rules, no template twice in one round among players). A reroll takes the next one from the queue.
  The draw for round n+1 happens when round n goes to voting, so devices can prefetch during voting and results.
  Changed host settings (rerolls, set shares) redraw the queues of rounds not yet started.
* `personalizedFor(player)` gains `upcoming`: the ids of the player's own next template and the next 3 candidates
  (only their own, never other players'). It refills after every reroll.
* Voting: when writing closes, each device gets the template ids of the voting order without authors or texts
  (`votingTemplates`), and loads a **rolling window of the next 3**. Not all at once: with many players the volume
  grows with players × players.
* The allowed set for 3.1: the player's `upcoming`, the voting templates of the running round, and the templates of
  finished rounds of this party (results, end gallery, saving a meme).
* Only for players without the sets, and only while the host streams. Devices with the sets change nothing.
* Recovery: the queues are host-only state and are saved with the game like the rest of `MemeState`.

### 3.3 Devices

* `MemeServerAccess` today exists only in browsers of the hosted website. New: a second source "pictures of the LAN
  host", available in apps and browsers, pointing at the player's host address. `MemePictureBytes` asks:
  own library → disk cache → host. The existing placeholder, retry and LRU memory cache are reused.
* Prefetcher (`MemePrefetcher`): watches the personalized snapshot, loads `upcoming` and the voting window in the
  background, one picture after another, largest last. Pictures above 20 MB (the Dänemark set has GIFs of up to
  48 MB) are loaded only when they are next, and their still frame first.
* Disk cache:
  * Browsers: IndexedDB database `quizmo-meme-stream` (blobs by SHA-256, plus an index with sizes and last use).
    IndexedDB is the only storage that works on `http://192.168…`: Cache API, OPFS and `navigator.storage.persist()`
    need https. Byte limit 1.5 GB, least recently used first.
  * Apps: a folder `meme-stream/` next to the media store, same limit and rules.
  * Cleared when the party ends, the lobby moves on, or the player leaves. Whatever a killed tab left behind is
    removed at the next start. Private tabs (tiny quota) fall back to the memory cache without an error.
  * Every picture is checked against its SHA-256 before it counts.
* Videos (MP4 loops) play from bytes as today. Only the picture on screen is decoded into memory.

### 3.4 Foreground service for the host (not experimental)

Android froze the host app tonight as soon as it went to the background. With streaming, every guest would lose its
pictures at that moment. While a room is open, the Android host runs a foreground service with a notification
("Quizmo hostet ein Spiel"), plus a partial wake lock while players are connected. It stops when the room closes.
This helps every game, so it is always on.

## 4. Test data (from `Downloads`)

| Package | Size | Content |
| --- | --- | --- |
| `Unbenanntes-Quiz_2026-12-18_01-55.quizmo-memes.zip` | 855 MB | 5 sets: Dänemark (523 JPG up to 6.9 MB, 8 GIFs median 8.4 MB, up to 48 MB), Kickbase Atzen, Lolo Schulzeit, Public Memes (1,739 small pictures), Salty Cocks |
| `make-it-meme_2026-12-18_01-40.quizmo-memes.zip` | 3.09 GB | the same plus **Public GIFs**: 6,375 MP4 loops, 2.07 GB, median 0.19 MB, p95 1.1 MB, max 8.1 MB, with posters (161 MB) |

What these mean for streaming: a typical template is 0.04–0.3 MB, so own + 3 candidates is about 1 MB per player
and round. The Dänemark GIFs are the worst case (4 × 48 MB) and the reason for the 20 MB rule in 3.3.

## 5. What I need to install

| What | Why | State |
| --- | --- | --- |
| Playwright WebKit, current version (`npx playwright@latest install webkit`, Microsoft's download, ~150 MB) | WebKit engine on Windows: web player, IndexedDB blobs, reload with cache, missing https-only APIs | an old build (`webkit-1668`) is there; it probably lacks WebAssembly GC and only tests the JS fallback, so I'd get the current one too |
| Android licenses (`flutter doctor --android-licenses`) | builds for the emulator | not all accepted |
| Android emulator `Pixel_9a_emu` (Android 37.2, x86_64) | a second Android player beside the Pixel and the Pad, and a host in the emulator | exists |
| Windows app build (Visual Studio 2026) | Windows as host and as player | exists |
| Chrome, Edge | web player | exist |
| Optional: `ios-webkit-debug-proxy` or inspect.dev | console of Safari on your iPhone over USB | only if Playwright WebKit and your own iPhone test leave questions open |

Nothing replaces the real iPhone: Safari's memory limit, tabs killed in the background and the iOS quota cannot be
simulated on Windows.

## 6. Test plan

### 6.1 Automated (every commit)

* Engine (`test/core/engine/meme_candidates_test.dart`): queue drawn with the round, rerolls take from the queue,
  fairness counts unchanged, nobody gets another player's template, redraw on changed settings, recovery restores
  queues, `personalizedFor` shows only own `upcoming`, guests and TV never see candidates.
* Host routes (`test/backend/meme_stream_routes_test.dart`): only joined players, only allowed pictures, 404 for
  everything else, ranges, parallel limit, switch off = 404, relay never answers.
* Device (`test/core/net/meme_lan_pictures_test.dart`): order library → cache → host, SHA-256 check, byte limit and
  LRU, cleanup at party end and at the next start, private-mode fallback.
* Prefetcher: own + 3, refill after reroll, voting window of 3, large pictures last.
* `preview_parity_test` unchanged (the preview never streams), `snapshot_delta_test` with the new personalized
  fields.
* Load test (`tool/bench/load_test.dart --meme-stream`): 15 / 30 simulated players without sets, the 855 MB
  package, measure prefetch time per round and host memory on this PC.

### 6.2 Manual matrix (after the build, with the 855 MB and the 3.09 GB package)

Host on the Pixel (streaming on, foreground service), players:

| Player | Checks |
| --- | --- |
| Chrome on Windows (web player) | join without sets, rounds with rerolls, voting, results, reload mid-round (cache), end of party (cache empty) |
| Playwright WebKit on Windows | the same; plus IndexedDB blobs of the Dänemark GIFs, JS fallback, http-only behaviour |
| Android emulator (app) | the same in the app, disk cache folder, app killed and reopened |
| OnePlus Pad (app and Chrome) | the same, real Wi-Fi |
| Windows app as player | the same |
| Your iPhone (Safari) | memory with GIF rounds, tab in the background / screen locked mid-round, private tab, quota |

Plus: Windows app as host with emulator and Chrome as players; host switch off (everything as before);
the foreground service with the host in the background and the screen off for 10 minutes.

I can drive Chrome and Playwright WebKit myself, run the emulator, and install and observe the apps on the Pixel and
the Pad over adb. The iPhone test is yours; I'll prepare a short checklist for it.

## 7. Order of work (one commit per ticket, build number per commit)

1. Foreground service for the Android host (+ test that it starts and stops with the room).
2. Host routes only for joined players (also the #209 download).
3. Engine: candidate queues, `upcoming`, voting templates (tests first).
4. Host picture route + streaming switch.
5. Device: LAN picture source, prefetcher, disk cache, cache switch.
6. Load test, then the manual matrix; fixes.
7. Patch notes (draft, `approved: false`), AGENTS.md, docs; push to develop for the beta.

Builds and installs on the emulator, Pixel, Pad and Windows are part of step 6, as you asked.

## 8. Risks and open points

* Wi-Fi quality decides a lot; the placeholder and retry only soften slow networks.
* Very large GIFs remain slow on every path.
* iOS may still kill the tab; the disk cache makes the reload cheap but not free.
* The candidate queue changes when exactly a template is drawn; fairness is kept by the same counters, which the
  tests must prove.
* The old Playwright WebKit may not run the WebAssembly build; then only the JS fallback is tested there.
