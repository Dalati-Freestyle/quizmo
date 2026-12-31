# Quizmo

**English** · [Deutsch](README.de.md)

Quizmo turns your living room into a quiz show. One device runs the quiz,
everybody else plays along in the browser on their phone, and a TV shows
what is happening. It works in your Wi-Fi without internet and without
accounts, or over the internet under your own domain.

<p align="center">
  <img src="docs/images/tv-stage.png" alt="TV stage: a multiple choice question with timer and team standings" width="70%">
  <img src="docs/images/player-phone.png" alt="Player view on a phone: the same question with its answers" width="18%">
</p>

[**Download the latest release**](https://github.com/Dalati-Freestyle/quizmo/releases/latest)
· [Get started](#get-started) · [What Quizmo can do](#what-quizmo-can-do)
· [What's new](#whats-new)

## What it looks like

| | |
| --- | --- |
| <img src="docs/images/tv-lobby.png" alt="TV lobby with the QR code and address to join"> | <img src="docs/images/host-dashboard.png" alt="Host dashboard: the current round with incoming answers, the question list, the leaderboard and the players"> |
| **TV lobby.** Players scan the code or type the address. | **Host dashboard.** Start questions, watch the answers come in, reveal the solution. |
| <img src="docs/images/editor.png" alt="Quiz editor with quiz details, teams, questions, table import, slides and look"> | <img src="docs/images/meme-party-tv.png" alt="Meme-Party on the TV: a captioned meme is being rated"> |
| **Editor.** Build your own quiz: questions, teams, slides, look. | **Meme-Party.** Everybody captions a picture, the room rates the results. |

<p align="center">
  <img src="docs/images/meme-party-player.png" alt="Meme-Party on a phone: captioning a template" width="22%">
</p>

The pictures are rendered from the app itself; the cat is a drawn stand-in
for your own meme templates, which Quizmo does not ship.

## What Quizmo can do

**Six ways to play**

* **Standard:** question after question, solutions after each one or only at the end.
* **Jeopardy:** a board of categories and points, with Daily Double and stealing.
* **Pokerchips:** teams bet chips on every question before they answer.
* **Biggest Snowflake:** there is no right answer; the rarest answer wins.
* **Knock-out:** everybody starts with lives, a miss costs one.
* **Meme-Party:** no questions at all; players caption meme templates and rate each other's memes.

**Many kinds of questions**

Multiple choice (one or several right answers), true/false, buzzer, free
text, estimation, ordering, matching, finding a place on a map, marking a
spot in a picture, and creative tasks (draw something or take a photo; the
host or the players pick the best). Questions and solutions can carry
pictures, audio, video files, YouTube videos, code and maps.

**For the evening**

* A warm-up in the lobby: who presses first after the signal?
* Play solo or in teams; team mates see each other's input, talk in their own team chat and give one answer together. Teams can be drawn at random.
* Your own picture next to your name, on the phones and on the TV.
* Jokers (for example double points, fewer answers, extra time, asking the other teams), hints that cost points, and pictures that are uncovered step by step.
* Slides between the questions for breaks, categories or announcements.
* Chat and emoji reactions, which the host can switch off.
* Ten looks, from the circus stage to arcade or comic, dark or light, plus your own logo, colours and font per quiz. Team colours for colour blindness.
* A second phone can serve as a remote control for the host, and an autopilot can run a quiz by itself.
* At the end: awards for the best moments, standings, a score chart, and the game protocol as a PDF.

**Around the quiz**

* An editor for every format and question kind, with undo, version history, a quality check and a preview that plays the quiz with simulated players.
* A question pool that collects every question you have written, with tags and difficulty; draw a random quiz from it.
* Statistics per question after real games (how often it was answered right, how long it took).
* Edit a quiz together with others in the browser.
* A meme creator for in between: caption a template or your own picture, crop it, save or share it.
* Self-paced mode: publish a quiz with a deadline on your own server; everybody plays when they have time.
* Let an AI assistant write a quiz: Quizmo ships a guide that teaches it the file format ([English](docs/ai-quiz-guide.en.md), [German](docs/ai-quiz-guide.md)).
* Quizzes are single `*.quizmo.json` files with their media inside, easy to share and back up. The apps also send a quiz, or your whole library, straight to another device in the Wi-Fi.

**Fair buzzers.** The buzzer opens on all devices at the same moment, and what
counts is when you press, not when it reaches the host. Quizmo keeps measuring
the clock and the network delay of every device for that, so the fastest finger
wins and not whoever sits closest to the router. If two press at the same
moment, a short duel decides.

The app speaks English and German.

## Get started

### 1. Download

Get the files from the [latest release](https://github.com/Dalati-Freestyle/quizmo/releases/latest):

| You want to | Download | Notes |
| --- | --- | --- |
| Host or play on **Windows** | `quizmo-…-windows-x64-setup.exe` (installer) or `…-windows-x64-portable.zip` | The installer is not code-signed, so SmartScreen may warn. |
| Host or play on **Android** | `quizmo-…-android.apk` | Self-signed; Android asks once whether to allow the installation. |
| Run your own **server** (Docker) | `quizmo-…-docker-deploy.zip`, and the image from the registry or `…-docker-linux-amd64.tar.gz` | For games over the internet, see [Host it yourself](#host-it-yourself). |

Players and the TV need **no download**: a browser is enough. Installed apps
look for updates themselves. There are no release builds for macOS, iOS or
Linux desktops; those devices join in the browser
([all platforms](docs/platforms-and-modes.md#platforms)).

### 2. Host

1. Open Quizmo and choose **Host a quiz**.
2. Pick a quiz from the library (three example quizzes are included) and start hosting.
3. In the **Server** section choose **Local network** and start the server. It shows the address and QR codes for players and the TV.
4. When everybody is in, press **Start quiz** and start the first question. After the last one, **Finish quiz** shows the final page.

Before the first question the optional
[tech check](docs/hosting-guide.md#tech-check-before-the-game) finds
connection problems. Everything else a host can do is in the
[hosting guide](docs/hosting-guide.md). Before you host, the
[quality check](docs/quality-check.md) in the editor points out missing
solutions, duplicate answers and other slips.

### 3. Play

Scan the QR code or open the host's address (for example
`http://192.168.1.42:8080`) in any browser on the same Wi-Fi, enter a name
and pick or create a team. The app finds games in the Wi-Fi by itself.
Reloading the page keeps you in the game.

### 4. TV

Open the address with `/tv` at the end (`http://192.168.1.42:8080/tv`) in
the browser of a smart TV, a streaming stick or a laptop on the big screen.
The TV only watches: lobby with the join code, questions, timers, standings
and the final page.

### Your own quizzes

Create them in the editor, import a `*.quizmo.json` file, bring your
questions in from a CSV or Excel table ([table import](docs/table-import.md)),
or have an AI assistant write one (settings → "Create a quiz with AI").

## Host it yourself

For games with people who are not in your Wi-Fi, run the Quizmo server under
your own domain. The host then plays in the browser at `https://your-domain`
or in the installed app (choose **Own server** instead of **Local network**)
and shares an invitation link; players and TVs join through it in the browser.
If you like, the game is encrypted end to end (experimental).

* [Internet hosting](docs/internet-hosting.md): domain, Docker setup, session lifetime, security.
* [Deployment of a release](deploy/README.md): the files of the deployment ZIP, private servers, server-side meme sets.
* [Hosting guide](docs/hosting-guide.md): running a game, session access and moderation, reports, recovery after a crash, manual corrections.
* [Platforms, LAN and internet mode, data and limits](docs/platforms-and-modes.md): what runs where, how the two modes differ, where your data lives.
* [Home Assistant](docs/home-assistant.md): let lights and devices react to the game.

## For developers

Quizmo is a Flutter app (Dart 3); the host app carries its own HTTP and
WebSocket server and serves the web player to its guests.

```powershell
flutter pub get
dart run tool/bundle_web_client.dart   # packs the web player into the host
flutter run -d windows
flutter analyze
flutter test
```

* [Developer guide](docs/developer-guide.md): architecture, folder structure, running from source, releases, network contract, extending Quizmo.
* [AGENTS.md](AGENTS.md): the binding rules of the code base.
* [Quiz file format](docs/quiz-file-format.md) and [question types and media](docs/question-types-and-media.md).
* [Performance and load tests](docs/performance.md), [accessibility audit](docs/accessibility-audit.md).
* AI guides: quiz files ([English](docs/ai-quiz-guide.en.md), [German](docs/ai-quiz-guide.md)), tagging meme templates ([English](docs/ai-meme-guide.en.md), [German](docs/ai-meme-guide.md)).

## What's new

Every version is published with its patch notes on the
[Releases page](https://github.com/Dalati-Freestyle/quizmo/releases). The
patch notes are also kept in the `release-notes/` folder of the repository.
