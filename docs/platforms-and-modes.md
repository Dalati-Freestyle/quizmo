# Platforms, modes, data and limits

The technical overview behind the [README](../README.md): what runs on which
platform, how LAN mode and internet mode differ, where data lives, and the
feature list in detail.

Quizmo runs in two modes:

* **LAN mode (native apps):** the host app runs an **embedded HTTP and
  WebSocket server** in its own process. Guests on the same network open the
  host's address or scan a QR code; no internet and no install are needed.
* **Internet mode (your domain):** the host plays in a browser under an HTTPS
  domain or in an installed app that uses your server (since 1.11.0); players
  and TVs join an internet room through an invitation link, relayed by the Quizmo server (see [Internet hosting](internet-hosting.md#internet-hosting-under-your-domain)).

Buzzer races are decided by **latency-compensated timestamps**, not by who
sits closest to the access point (see
[clock synchronisation](developer-guide.md#42-clock-synchronisation-architecture-rule-3)).

## Platforms

| Platform | Host (LAN server) | Player | TV | Notes |
| --- | --- | --- | --- | --- |
| Windows | Yes, also on your own server | Yes | Browser | Release: unsigned installer and portable ZIP (x64). YouTube opens in the default browser. |
| Android | Yes, also on your own server | Yes | Browser | Release: self-signed APK. Cannot read Wi-Fi passwords; import the QR screenshot of "Share Wi-Fi" instead. |
| macOS / iOS | Yes (from source) | Yes | Browser | No release builds are published. |
| Linux desktop | No (no Linux runner in this project) | Browser | Browser | Use the web player; the Linux server image is internet mode only. |
| Web browser | Internet mode only (no listening sockets in a browser) | Yes | Yes | The web player is served by the LAN host or the internet server. |
| Server (Docker, Linux amd64) | Internet relay | – | – | ARM64 images are not built. |

## Quick start in both modes

**Host (LAN):** install the app, choose **Host a quiz**, pick a quiz from the
library (three example quizzes are included) and start hosting. Start the
server in the **Server** section; it shows the LAN address, alternative
addresses and QR codes for players and the TV. Optionally run the
[**Tech check**](hosting-guide.md#tech-check-before-the-game) (dashboard app
bar) before the first question, then **Start quiz**. After the last question,
**Finish quiz** shows players and the TV the final page.

**Host (internet):** open `https://your-domain`, choose **Host a quiz**, select
a quiz and start hosting. In an installed app choose **Own server** in the
**Server** section instead. Share the invitation link and its `/tv` link. Keep
the host tab or app open and the device awake.

**Player:** open the host's address (`http://<host>:8080`) or the invitation
link in any browser, or scan the QR code; enter a name and pick or create a
team. The native app finds LAN hosts automatically. Reloading the page keeps
you in the same game while the session runs.

**TV:** open `http://<host>:8080/tv` (or the invitation's `/tv` link) in a TV
browser, streaming stick or casted tab. The TV only watches: it shows the
lobby with join QR codes, questions, timers, standings and the final page.

**Create quizzes:** in the quiz library and editor (all question types and
formats, media, preview with bots), by importing a `*.quizmo.json` file, or
with an AI assistant using the AI quiz guide ([English](ai-quiz-guide.en.md),
[German](ai-quiz-guide.md)).

## LAN mode and internet mode

| Topic | LAN server (native host app) | Internet relay (your domain) |
| --- | --- | --- |
| Where the game runs | In the host app; guests connect directly to it. | In the host's browser tab or app; the server relays traffic between host, players and TVs. |
| Reachability | Same network only. Pick the address shown first; alternatives stay visible (see [“The address times out”](developer-guide.md#331-the-address-times-out--picking-the-right-local-ip)). | Anyone with the invitation link. |
| Access control | Optional join code and host approval; anyone on the network can try to join. | Same session access, plus secret 192-bit room links; optional Basic Auth reverse proxy for private servers ([deploy/README.md](../deploy/README.md)). |
| Origins / CORS | Permissive CORS (`*`) so browser players from another origin can join; the bundled player is same-origin. | Only `PUBLIC_ORIGIN` is accepted for browsers, CORS is not opened. |
| Transport security | Plain HTTP/WS in your network. | HTTPS/WSS via Caddy. |
| Session lifetime | As long as the host app runs. Saved-game recovery restores a crash. | Until the host stops or closes its tab or app; at most 12 h. A lost connection or a server restart only pauses the game while the host tab stays open. |
| Reconnect | Players, TVs and the host recover automatically; the host can resume a saved game. | Host, players and TVs reconnect to the same room automatically; the link stays valid. Reloading the host tab still creates a new room with a new link. |
| Guest Wi-Fi on the TV | Yes (stored encrypted on the host device). | Never forwarded through the relay. |

## Data, backups and known limits

* **Quiz library:** stored locally on the host device (native app storage, or
  the browser's storage for the origin/profile in internet mode). There is no
  account or cloud copy. **Back up by exporting** quizzes as `*.quizmo.json`
  (with embedded media) and import them elsewhere.
* **Running games:** the native host saves recovery checkpoints automatically
  ([Interrupted games and recovery](hosting-guide.md#interrupted-games-and-recovery)). Players
  and TVs keep nothing permanently; the final protocol is gone after the host
  closed the session and the page is reloaded, so download the PDF first.
* **Media:** the editor accepts files of up to 20 MiB by default (an advanced
  setting lifts this limit) and ten attachments per question. Players and TVs
  download media only when a question or solution is published, or encrypted
  in advance in the lobby. YouTube and maps need internet.
* **Fairness:** timestamps are validated, but a modified client can still
  shift its timing within the allowed window; Quizmo is no anti-cheat system.
* **Quiz files:** newer apps read all older files; older apps ask for an update
  when a file needs a newer schema ([quiz file format](quiz-file-format.md)).

## Features in detail

| Area | What exists today |
| --- | --- |
| Formats | Standard (solutions after each question or at the end), Jeopardy (board, Daily Double, steals, optionally everybody may answer, minus points), Pokerchips (stakes per team), Biggest Snowflake (the rarest answer wins), Knock-out (lives), Meme-Party (captioning and rating meme templates, no questions; with a bonus for few rerolls, guessing the authors and a finale if the host wants them). |
| Question types | Multiple choice (single and multiple answers), buzzer, short answer (typo tolerance, optional manual grading), ordering, matching, estimation, true/false, map location, picture spot, creative tasks (drawing or photo). Every type works in Standard, Jeopardy, Pokerchips and Knock-out; Biggest Snowflake plays the kinds with a fixed set of answers (multiple choice, true/false, ordering, matching). See [question types and media](question-types-and-media.md). |
| Media | Images, audio (playback limit), MP4, YouTube, code, OpenStreetMap maps on questions and solutions; uploads travel inside the quiz file. |
| Teams and scoring | Solo or teams, teams drawn at random, team chat, fixed points, speed bonus, buzzer ranking, adjustable penalty for wrong answers (fixed, percent of the question or of the own total), manual grading, manual point changes for players or teams with a mandatory reason, undo via counter-corrections. |
| Hosting | Session access (join code, host approval, lobby lock, kick/ban), player merge, team assignment, recovery after a crash, customisable admin view, edited in place ("Customise view": drag the tiles, change colour and visibility on the tile; order, colours, optional sections hidden, every section collapsible with the state remembered, a library of named layouts, layout export and import), tech check before the game. |
| Players and TV | Own pictures, warm-up game in the lobby, timer on the player device, buzzer that opens everywhere at once with clock sync and a duel for ties, awards, final page with standings, protocol view and PDF download; TV view with QR codes, guest Wi-Fi code, standings and end screen. |
| Reports | Final report with CSV export for the host; the game protocol (standings, all questions, answers and corrections with reasons) for players and TV at the end. |
| Memes | Meme library with sets, meme creator (caption, crop, save as PNG, MP4 or GIF). |
| Editor | Quiz library (local; a quiz or the whole library goes to another app in the Wi-Fi), quality check, table import (CSV/Excel), editor for every type and format, preview with simulated players, import/export as one `*.quizmo.json` file, example quizzes, AI quiz guide download in the settings. |

More documentation: [hosting guide](hosting-guide.md),
[internet hosting](internet-hosting.md), [developer guide](developer-guide.md),
[quiz file format](quiz-file-format.md),
[deployment of the internet server](../deploy/README.md).
