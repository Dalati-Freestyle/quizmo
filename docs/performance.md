# Performance und Lasttests

Messprotokoll der Performance-Tickets aus Milestone 1.8.1 (#120, #121, #125). Alle Werte lassen sich mit den Werkzeugen
in `tool/bench/` wiederholen; die Rohdaten liegen in `docs/benchmarks/*.json`, die Diagramme erzeugt
`python tool/bench/charts.py`.

**Messrechner:** Windows 11 Pro, AMD Ryzen 9 5900X (12 Kerne / 24 Threads), 32 GB RAM, Bibliotheksordner auf einer
NVMe-SSD (WD SN850X-Klasse, Laufwerk C:), Dart 3.13 (VM, JIT über `dart run`). Werte auf Android, iOS und in
Browsern stehen unten unter „Offen“: sie brauchen echte Geräte.

## 1. Lokale Bibliotheken: ein JSON-Dokument → Index + Medienspeicher (#125)

### Ausgangslage
Quiz-Bibliothek, Fragenpool, Versionsverlauf und Meme-Bibliothek waren je **ein JSON-Dokument**, in dem jedes Bild,
jeder Ton und jedes Video als Base64-Text steckte. Gemessen am Code:

* Jedes Laden las das ganze Dokument, dekodierte jedes Medium und **prüfte es erneut per SHA-256**.
* Im Speicher lag jedes Medium als Base64-Text *und* dekodiert, zusätzlich der JSON-Baum.
* `PersistentQuizRepository.save(quiz)` **las und schrieb bei jeder Änderung die ganze Bibliothek**.
* Browser: ein einzelner String ist in Chrome auf rund 512 MB begrenzt – große Meme-Bibliotheken passten nicht.

### Umbau
* Jede Bibliothek ist ein kleines **Index-Dokument** (erster Schlüssel `"mediaStore":1`), jedes Medium liegt **einmal,
  unverändert, unter seiner SHA-256-ID** im gemeinsamen Medienspeicher (Apps: Ordner `media/<aa>/<id>`, Browser:
  IndexedDB `quizmo-media`, ein Eintrag pro Medium).
* Speichern schreibt nur unbekannte Medien und den Index; ein Quiz wird in den rohen Index eingesetzt, ohne die anderen
  zu dekodieren. Quiz, Pool-Kopie und Versionen teilen sich dieselben Dateien; ein schwacher Cache teilt die Bytes im
  Speicher.
* Der Verlauf lädt Medien erst beim Wiederherstellen.
* Alte Dokumente werden beim ersten Laden verlustfrei übertragen; die alte Datei bleibt als Sicherung
  (`library.before-media.json`). Verwaiste Medien räumt `sweepSharedMedia` auf.

### Messaufbau
`dart run tool/bench/run_library_bench.dart <label>` erzeugt synthetische Bibliotheken (Bilder zu je 200 KB,
nicht komprimierbar wie echte Fotos; Quizze mit 20 Bildern) und misst jede Größe **in einem eigenen Prozess**:
alles speichern (wie ein Import), Laden in einem frischen Repository (wie ein App-Start), eine kleine Änderung
speichern (Textfeld bzw. Quizname) und die Speicherspitze des Prozesses (`ProcessInfo.maxRss`, inklusive der vom
Messwerkzeug erzeugten Daten). „Vorher“ ist der Stand vor dem Umbau (Commit vor `#125`).

### Ergebnisse

| Bibliothek | Größe | Laden | Kleine Änderung speichern | Alles speichern | Speicherspitze | Auf der Platte |
| --- | --- | --- | --- | --- | --- | --- |
| Memes | 50 MB | 0,96 s → **0,10 s** | 0,52 s → **0,03 s** | 0,52 s → 0,77 s | 738 → **445 MB** | 66 → 50 MB |
| Memes | 150 MB | 2,88 s → **0,24 s** | 1,42 s → **0,04 s** | 1,54 s → 2,22 s | 1590 → **893 MB** | 200 → 150 MB |
| Memes | 300 MB | 5,14 s → **0,47 s** | 3,03 s → **0,06 s** | 2,84 s → 4,09 s | 2964 → **1510 MB** | 400 → 300 MB |
| Memes | 600 MB | 10,68 s → **1,10 s** | 5,75 s → **0,09 s** | 5,60 s → 8,92 s | 5676 → **2732 MB** | 800 → 600 MB |
| Quizze | 50 MB | 0,79 s → **0,12 s** | 1,21 s → **0,04 s** | 8,73 s → 1,04 s | 775 → **447 MB** | 66 → 50 MB |
| Quizze | 100 MB | 2,18 s → **0,20 s** | 3,33 s → **0,04 s** | 40,09 s → 1,74 s | 1295 → **629 MB** | 133 → 100 MB |
| Quizze | 200 MB | 3,25 s → **0,43 s** | 5,13 s → **0,06 s** | 150,98 s → 3,69 s | 2290 → **1031 MB** | 267 → 200 MB |

![Meme-Bibliothek laden](benchmarks/library-memes-loadMs.svg)
![Meme-Bibliothek: kleine Änderung speichern](benchmarks/library-memes-saveSmallChangeMs.svg)
![Meme-Bibliothek: Speicherspitze](benchmarks/library-memes-maxRssMb.svg)
![Quiz-Bibliothek laden](benchmarks/library-quizzes-loadMs.svg)
![Quiz-Bibliothek: kleine Änderung speichern](benchmarks/library-quizzes-saveSmallChangeMs.svg)
![Quiz-Bibliothek: alles speichern](benchmarks/library-quizzes-saveAllMs.svg)

### Bewertung
* **Laden** wird etwa 10-mal schneller (600 MB Memes: 10,7 s → 1,1 s), **kleine Änderungen** 60- bis 85-mal
  (5,8 s → 0,09 s): nur noch der Index wird geschrieben.
* **Quizze nacheinander speichern** (z. B. ein Import vieler Quizze oder jede Bearbeitung) wächst nicht mehr
  quadratisch: 52 Quizze mit 200 MB 151 s → 3,7 s.
* **Speicher** etwa halbiert, **Platte** −25 % (kein Base64 mehr).
* **Erstes vollständiges Speichern** großer Meme-Bibliotheken ist langsamer (600 MB: 5,6 s → 8,9 s), weil 3.000
  einzelne Dateien statt einer geschrieben werden. Das passiert einmal (Migration, großer Import) und zeigt jetzt
  einen Fortschrittsbalken.
* Akzeptanzkriterium „3.000 Bilder öffnen in unter 1 s“: auf dem Messrechner 1,1 s inklusive aller Bildbytes. Ein
  bedarfsweises Nachladen der Vorschaubilder (statt alle Bytes beim Start) würde das weiter senken; es ist nicht
  umgesetzt (siehe „Offen“).

### Import
Quiz-, Pool- und Meme-Importe parsen im Hintergrund und zeigen einen Fortschrittsdialog (Schritt, gespeicherte Medien
„n von m“).

**Meme-ZIP auf Android (1.8.1+143).** Ein großes Archiv (`public-memes`, aus OneDrive) brach auf einem Android-Handy
mit „Bild … ist beschädigt“ ab. Zwei Ursachen:
* Jedes Bild wurde in Base64 umgewandelt und zur Prüfung wieder dekodiert. Das kostete ein Vielfaches der
  Archivgröße an Speicher.
* Ein Speicherfehler beim Prüfen wurde abgefangen und als beschädigtes Bild gemeldet.

Jetzt behält `MediaAsset.upload` die Rohbytes und hasht einmal. Nur echte Formatfehler gelten als „kein gültiges Bild“,
und eine falsche Prüfsumme hat eine eigene Meldung. In den Apps liest der Hintergrund-Isolate das Archiv Eintrag für
Eintrag von der Platte (`decodeMemeArchiveFile`), statt es im UI-Isolate zu halten und hinüberzukopieren.

Messung: `dart run tool/bench/meme_import_bench.dart <zip>` mit einem Archiv von 656 MB und 4.729 Bildern, auf dem
Messrechner.

| | Zeit | Speicherspitze |
| --- | --- | --- |
| vorher (Base64, Bytes in den Isolate kopiert) | 17,5 s | 4,1 GB |
| Rohbytes, Bytes in den Isolate kopiert (so bleibt es im Browser) | 7,5 s | 3,1 GB |
| Rohbytes, Datei im Isolate eintragsweise gelesen (Apps) | 7,6 s | 1,8 GB |

Der Rest sind im Wesentlichen die Bilder selbst: Der Import hält alle Bilder, bis er entschieden hat (Abgleich,
Duplikate), und schreibt sie erst danach in den Medienspeicher. Sie direkt beim Lesen zu speichern, steht unter „Offen“.
Ein Archiv, das wirklich unvollständig kopiert wurde, meldet weiterhin „beschädigt: Inhalt passt nicht zur
Prüfsumme“.

## 2. Lasttest des Hosts (#121)

### Messaufbau
`dart run tool/bench/load_test.dart 10 25 50 100 120` startet einen echten `EmbeddedServer` mit echter Engine und
simuliert die Spieler mit dem echten Client (`core/net`) in eigenen Prozessen zu je 25 Spielern
(`tool/bench/load_clients.dart`), damit der Lastgenerator nicht selbst zum Engpass wird und die gemessene
Speicherspitze die des Hosts ist. Ablauf je Stufe: Beitreten mit 10 Spielern pro Sekunde (wie ein Raum, der sich füllt),
fünf Multiple-Choice-Fragen (Antwort nach 0,2–2 s, dazwischen alle 300 ms ein Entwurf), eine Buzzer-Frage, bei der
jeder Spieler zu einem festen Host-Zeitpunkt drückt (10 ms Abstand). Gemessen: Zeit vom Start einer Frage bis der
Snapshot auf jedem Gerät ist, Speicherspitze des Hosts, Größe eines Snapshots und ob die Buzzer-Reihenfolge den
berechneten Host-Zeitstempeln folgt (Regel 3). Alles auf einem Rechner über Loopback: Netzwerklatenz ist nicht
enthalten, die Rechenarbeit des Hosts schon.

### Gefundene Engpässe und Änderungen
1. **Jeder Zustandswechsel wurde für jede Verbindung einzeln als JSON kodiert** (der gesamte Spielstand pro Spieler).
   Jetzt wird der gemeinsame Spielstand einmal pro Übertragung kodiert und in jede Nachricht eingesetzt; nur
   persönliche Teile (eigene Antworten, Poker-Einsatz, eigenes Meme) werden pro Spieler erzeugt.
2. **Jede einzelne Antwort löste eine Übertragung an alle aus** (100 Antworten × 100 Empfänger je Frage). Jetzt geht
   die erste Änderung sofort hinaus, weitere innerhalb von 40 ms gesammelt am Ende dieses Fensters
   (`SocketHub.broadcastInterval`). Fairness und Reihenfolge hängen an Zeitstempeln, nie am Versandzeitpunkt.
3. **Harte Grenze von 128 Geräten pro Raum** (Spieler, TVs und Co-Hosts zusammen, Schutz gegen Fluten). Ein Gerät
   darüber wurde bisher stumm getrennt; der Spieler sah nur „Verbindung getrennt“, das Server-Log nichts. Jetzt
   bekommt es die Meldung „Der Raum ist voll“, und das Log warnt. Die Grenze selbst ist unverändert.
4. **Ansturm:** Wenn über 100 Geräte gleichzeitig (nicht nacheinander) beitreten, kommen Beitrittsantworten so spät,
   dass Clients nach ihren Zeitlimits aufgeben. Mit 10 Beitritten pro Sekunde tritt das nicht auf.

### Ergebnisse (vorher → nachher)

| Spieler | Snapshot Median | p95 | langsamstes Gerät | Speicher Host | Snapshot-Größe | Buzzer nach Zeitstempel |
| --- | --- | --- | --- | --- | --- | --- |
| 10 | 4 → **2** ms | 29 → **43** ms | 29 → **44** ms | 420 → **414** MB | 4 KB | ja → ja |
| 25 | 7 → **7** ms | 46 → **46** ms | 47 → **47** ms | 429 → **425** MB | 8 KB | ja → ja |
| 50 | 16 → **10** ms | 41 → **48** ms | 43 → **50** ms | 476 → **451** MB | 16 KB | ja → ja |
| 100 | 2826 → **50** ms | 4009 → **55** ms | 6379 → **56** ms | 1425 → **469** MB | 31 KB | ja → ja |
| 120 | 4243 → **47** ms | 6117 → **54** ms | 6791 → **57** ms | 2745 → **472** MB | 37 KB | **nein** → ja |

![Snapshot Median](benchmarks/load-snapshotP50Ms.svg)
![Snapshot langsamstes Gerät](benchmarks/load-snapshotMaxMs.svg)
![Speicher Host](benchmarks/load-hostMaxRssMb.svg)

### Bewertung
* Bis 50 Spieler war der Host schon vorher schnell; ab 100 Spielern brach er ein (Median 2,8 s, langsamstes Gerät
  6,8 s, 2,7 GB Speicher). Nach den Änderungen bleibt jede Stufe bis zur Raumgrenze bei rund 50 ms (darin bis zu
  40 ms Bündelung) und unter 500 MB.
* Bei Überlast kamen Buzzer-Drücke nach dem 350-ms-Fenster an und konnten nicht mehr nach Zeitstempel einsortiert
  werden (120 Spieler, vorher). Nach den Änderungen stimmt die Reihenfolge in jeder Stufe.
* **Empfehlung:** Desktop-Host bis zur Raumgrenze von 128 Geräten. Die Werte für Android-Hosts, Relay (VPS) und echtes
  WLAN fehlen noch (siehe „Offen“).

## 3. Web-Player als WebAssembly (#120)

### Messaufbau
Derselbe Commit zweimal gebaut: `flutter build web --release` (JavaScript) und `flutter build web --release --wasm`
(WebAssembly mit JavaScript-Rückfall). Größen mit `python tool/bench/web_sizes.py`, Ladezeit im Chromium-Browser
der Desktop-App über `dart run tool/bench/serve_web.dart` (die MIME-Typen des Hosts; der Server setzt einen
Zeitstempel beim Flutter-Ereignis `flutter-first-frame`), je drei Ladevorgänge, Median. Loopback, schneller Desktop.

### Ergebnisse

| | JavaScript | WebAssembly |
| --- | --- | --- |
| Programm beim Start | `main.dart.js` 6,9 MB | `main.dart.wasm` 7,8 MB (+13 %) |
| Renderer beim Start | CanvasKit 5,2 MB (vom gstatic-CDN) | skwasm 3,4 MB (lokal) |
| Nachgeladene Teile (deferred) | 53 Teile, 2,1 MB | **keine**: alles im Hauptmodul |
| Paket `bundle.zip` | 37,9 MB | 40,6 MB (+7 %) |
| Erster Frame (3 Läufe) | 431 / 458 / 382 ms | 374 / 252 / 267 ms |

![Größe](benchmarks/wasm-size.svg)
![Erster Frame](benchmarks/wasm-first-frame.svg)

### Prüfpunkte
* Alle Pakete bauen ohne Wasm-Fehler. Die MIME-Typen des eingebetteten Hosts stimmen (`application/wasm`,
  `text/javascript` für `.mjs`), die Caddy-CSP erlaubt `wasm-unsafe-eval`. COOP/COEP sind nicht nötig
  (single-threaded skwasm) und wurden nicht eingeschaltet.
* **dart2wasm teilt deferred Imports nicht auf.** Editor, Host-Werkzeuge und Meme-Ansichten, die im JavaScript-Build
  erst bei Bedarf kommen, stecken im Wasm-Hauptmodul. Das verletzt die Regel „Web-Player laden sofort“ (AGENTS.md).
* Wasm zeigt den ersten Frame auf dem Desktop rund 40 % früher. Der Hauptgrund ist der kleinere, lokale Renderer.

### Flüssigkeit auf simuliertem Android
**Messaufbau.** Eine eigene Messseite (`tool/bench/frames/web_frames.dart`) spielt ein simuliertes Quiz: dieselbe
Engine, Bots und Autopilot wie die Quiz-Vorschau, 41 Teilnehmer. Sie zeigt nacheinander je 15 s echte Ansichten:
* die Handy-Ansicht eines Spielers (`LocalPlayerBoard`),
* den TV (`TvCanvas`),
* eine lange Liste, gescrollt im Tempo eines schnellen Wischens (4.000 px in 2,5 s).

Jeder Frame wird mit seiner Flutter-Arbeitszeit (Build + Raster, `FrameTiming`) aufgezeichnet; die ersten 3 s einer
Ansicht zählen nicht. `tool/bench/frames/run_frames.mjs` startet Chrome über das DevTools-Protokoll als Android-Handy
(Pixel 7: 412 × 915, Pixeldichte 2,625, Touch, Android-Kennung) und drosselt die CPU:
* 1x: Desktop,
* 4x: Android-Mittelklasse (wie Lighthouse),
* 6x: langsames Android.

Beide Builds wurden je 3 Mal gemessen, abwechselnd; die Tabelle zeigt den Median. Auswertung mit
`python tool/bench/frames/analyze_frames.py`, Rohdaten in `benchmarks/wasm-frames.json`.

**Ergebnisse.** Die drei Werte je Zelle sind:
* Anteil der Frames, die in 16,7 ms fertig werden (das Budget eines 60-Hz-Handys),
* gezeichnete Frames pro Sekunde,
* Arbeit pro Frame im 95. Perzentil.

| Ansicht, CPU | JavaScript | WebAssembly |
| --- | --- | --- |
| Spieler, Desktop | 100 % · 48/s · 4,1 ms | 100 % · 49/s · 2,0 ms |
| Spieler, 4x | 82 % · 32/s · 25,8 ms | **99 % · 47/s · 10,0 ms** |
| Spieler, 6x | 70 % · 21/s · 48,3 ms | **89 % · 32/s · 20,0 ms** |
| TV, Desktop | 100 % · 50/s · 6,5 ms | 100 % · 50/s · 3,4 ms |
| TV, 4x | 31 % · 16/s · 41,1 ms | **73 % · 25/s · 22,0 ms** |
| TV, 6x | 0 % · 9/s · 77,3 ms | **40 % · 15/s · 38,6 ms** |
| Liste, Desktop | 100 % · 170/s · 2,2 ms | 100 % · 169/s · 1,5 ms |
| Liste, 4x | 100 % · 127/s · 13,0 ms | **100 % · 165/s · 7,5 ms** |
| Liste, 6x | 65 % · 56/s · 28,7 ms | **99 % · 101/s · 14,1 ms** |

![Frames im Budget](benchmarks/wasm-frame-budget.svg)
![Arbeit pro Frame](benchmarks/wasm-frame-work.svg)
![Frames pro Sekunde](benchmarks/wasm-frame-fps.svg)

* Wasm braucht pro Frame etwa die Hälfte der Zeit, auf jeder Stufe. Auf dem Desktop fällt das nicht auf, weil beide
  im Budget bleiben. Auf einem langsamen Android entscheidet es, ob ein Bild ruckelt:
  * Die Spieler-Ansicht bleibt mit Wasm auf der Mittelklasse praktisch ruckelfrei.
  * Die Liste scrollt auf dem langsamen Gerät mit 101 statt 56 Bildern pro Sekunde.
* Die TV-Ansicht (1920 × 1080, auf das Handy skaliert) ist auf einem gedrosselten Handy mit beiden zu schwer. Ein
  echter TV hat aber meist eine eigene, stärkere Plattform oder bekommt JavaScript.
* Das Dekodieren eines Snapshots mit 120 Spielern (`GameState.fromJson`) dauert mit beiden gleich lang: unter 1 ms
  auf dem Desktop, 2–3 ms bei 6x. Der Gewinn kommt aus Layout und Zeichnen, nicht aus JSON.
* Ein erster, verworfener Durchlauf scrollte 80.000 px in 3 s. Da schaukelte sich JavaScript auf langsamen Geräten
  auf, auf bis zu 2,8 s pro Frame, weil jeder späte Frame noch mehr neue Einträge bauen musste. Wasm blieb dabei
  rund fünfmal flüssiger.

**Laden der echten App auf demselben simulierten Android.** Gemessen bis zum ersten Frame (`flutter-first-frame`),
mit leerem Cache:

| CPU, Netz | JavaScript | WebAssembly |
| --- | --- | --- |
| 4x, LAN | 1.991 ms | **1.601 ms** |
| 6x, LAN | 2.827 ms | **2.288 ms** |
| 4x, langsames 4G (150 ms, 1,6 Mbit/s) | 46,4 s | 48,7 s (+5 %) |

![Laden auf Android](benchmarks/wasm-load-android.svg)

Im WLAN des Hosts startet Wasm auch auf einem langsamen Handy rund 20 % schneller. Nur über eine sehr langsame
Leitung kostet das größere Hauptmodul etwas: 2,3 s bei fast 50 s Ladezeit. Bei JavaScript kam CanvasKit dabei vom
gstatic-CDN und lief durch dieselbe Drosselung.

Grenzen: Die Drosselung bremst nur die CPU des Browsers, nicht die GPU. Echte Handys haben schwächere GPUs und
thermische Grenzen. Die Bildwiederholrate des Messrechners (170 Hz) beeinflusst nur die Frames pro Sekunde der Liste.

### Entscheidung
**Umgestellt in 1.8.1.** `tool/bundle_web_client.dart` baut Release-Pakete mit `flutter build web --wasm`
(`--no-wasm` baut nur JavaScript).
Begründung: Wasm ist auf schwachen Handys deutlich flüssiger. Im LAN startet es sogar schneller, obwohl es 13 % mehr Programm lädt und keine deferred Teile kennt. Der
einzige gemessene Nachteil ist ein um 5 % längerer Start über eine sehr langsame Internetleitung. Browser ohne WasmGC
(Safari vor 18.2, viele Smart-TVs, Chrome vor 119) bekommen automatisch den JavaScript-Build. Für sie ändert sich nichts.

### Nebenbefund: Ressourcen vom CDN
Der Web-Build lädt **CanvasKit von `www.gstatic.com`** und eine **Roboto-Schrift von `fonts.gstatic.com`**, obwohl
CanvasKit im Paket liegt (Flutter-Standard ohne `--no-web-resources-cdn`). In einem Gäste-WLAN ohne Internet laden
Spieler und TVs den Renderer dann nicht vom Host. Das widerspricht „local-first“ und ist als eigene Aufgabe vorgeschlagen.

## Offen
* **Echte Geräte:** Host auf Android (Mittelklasse und älter), Relay auf dem VPS, Spieler über echtes WLAN mit
  Paketverlust, Framezeiten auf echten Android-Geräten und iPhones (simuliert: Abschnitt 3). Dafür wurden keine Geräte freigegeben; die Werkzeuge
  (`load_test.dart`, `serve_web.dart`) lassen sich darauf richten.
* **Meme-Bibliothek lazy laden:** Vorschaubilder erst laden, wenn sie sichtbar sind (statt aller Bytes beim Start),
  um bei 3.000 Bildern sicher unter 1 s zu bleiben.
* **ZIP-Import direkt in den Medienspeicher:** Die Apps lesen Archive schon eintragsweise (1.8.1+143), halten die
  Bilder aber bis zur Entscheidung im Speicher (1,8 GB bei 656 MB). Sie gleich beim Lesen in den Medienspeicher zu
  schreiben, würde sehr große Sets (Public GIFs, 2,3 GB) auf Android sicher machen.
* **Browser-Speicher:** Kontingent und belegten Platz in den Einstellungen anzeigen, einen Import, der nicht passt,
  vorher ablehnen.
* **Lasttest in CI:** eine feste kleine Stufe mit Schwellwert.

## Zusammenfassung

| Thema | Ergebnis |
| --- | --- |
| Bibliotheken laden (600 MB Memes) | 10,7 s → 1,1 s |
| Kleine Änderung speichern | 5,8 s → 0,09 s |
| 52 Quizze speichern | 151 s → 3,7 s |
| Host mit 120 Spielern, langsamstes Gerät | 6,8 s → 57 ms |
| Host-Speicher bei 120 Spielern | 2,7 GB → 472 MB |
| Web-Player als Wasm (umgestellt), langsames Android (6x) | Spieler-Frames im Budget 70 % → 89 %, Liste 56 → 101 Bilder/s, Start im LAN −19 % |
