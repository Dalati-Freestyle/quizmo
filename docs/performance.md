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
   *Nachtrag (#152):* Das ließ sich auf dem Messrechner nicht nachstellen; Ursache und Abhilfe stehen unter
   „Mehr als 128 Geräte und Ansturm“.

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

### Mehr als 128 Geräte und Ansturm (#152)

Die Raumgrenze ist seit 1.9.0 einstellbar (`RoomLimits`: Einstellungen → Erweitert → „Geräte pro Raum“, beim Relay
`QUIZMO_MAX_ROOM_DEVICES`). Dafür wurde der Lasttest erweitert und neu gemessen.

**Messaufbau.** Wie oben, mit vier Unterschieden: (1) Der Host speichert den Spielstand wie die App
(`SessionRecovery` in eine echte Datei); die Messungen von #121 liefen ohne Speichern (`--no-recovery`). Das ist
wichtig, weil jede Beitrittsantwort und jeder Snapshot auf das Speichern wartet. (2) Stufen 100, 150, 200, 300, 500.
(3) Zwei Arten beizutreten: „Raum füllt sich“ (10 Beitritte pro Sekunde, wie bisher) und „Ansturm“ (`--stampede`: alle
Geräte im selben Augenblick). (4) Jede Stufe zweimal (`--repeat=2`); die Tabellen zeigen beide Läufe als `a / b`.
Rechner: AMD Ryzen 7 3700X (8 Kerne, 16 Threads), 32 GB RAM, Windows 11 Pro, Dart 3.13.4, 13.12.2026. Host und alle
simulierten Spieler laufen auf demselben Rechner über Loopback und teilen sich die Kerne; 16–22 GB RAM waren frei, auf
dem Rechner liefen zeitweise andere Aufträge. Die Zahlen streuen deshalb (siehe die Abstände zwischen `a` und `b`) und
enthalten weder Netzwerk noch ein echtes Endgerät. Rohdaten: `docs/benchmarks/load-stampede-before.json`,
`load-stampede-after.json`, `load-ramp.json`.

**Der Ansturm ließ sich nicht nachstellen.** Mit dem Beitrittsweg von 1.8.1 (`--no-join-line --attempts=1`) traten
100 bis 500 Geräte im selben Augenblick ohne einen einzigen Abbruch bei (zehn Läufe). Woher die Beobachtung aus #121
stammt, ist nicht belegt; nahe liegt, dass die Stufe damals über der festen Grenze von 128 lag.

**Was einen Ansturm tatsächlich scheitern lässt,** zeigt eine Simulation (`--save-delay-ms`, kein echtes Gerät): Ein
Beitritt wird erst beantwortet, wenn der Spielstand gespeichert ist; alle Beitritte eines Ansturms warten auf dieselben
ein bis zwei Speichervorgänge. Der Client gab bisher 10 s nach seiner Anfrage auf, egal was der Host gerade tat.

| 200 Geräte im selben Augenblick | Beitrittsweg 1.8.1 | 1.9.0 |
| --- | --- | --- |
| Speichern dauert 3 s (simuliert) | 200 von 200 nach 7,9 s | 200 von 200 nach 7,9 s |
| Speichern dauert 6 s (simuliert) | **0 von 200**, alle geben nach 10 s auf | 200 von 200 nach 13,3 s |

Ob ein echtes Android-Gerät je so langsam speichert, ist nicht gemessen.

**Änderungen.**
1. *Warteschlange mit Rückmeldung:* Der Host meldet jedem wartenden Gerät, wie viele Beitritte vor ihm sind
   (`JoinQueuedMessage`, alle 2 s wiederholt). Der Client zählt sein Zeitlimit ab dem letzten Lebenszeichen statt ab
   der Anfrage und zeigt „Du bist Nummer n in der Reihe“ statt eines Fehlers. Ältere Clients ignorieren die Nachricht
   und verhalten sich wie bisher.
2. *Wiederholung mit Pause:* Ein gescheiterter Beitrittsversuch (Host nicht erreichbar, keine Antwort) wird bis zu
   zweimal wiederholt, mit wachsender, zufällig gestreuter Pause (`RetryBackoff`), damit Geräte, die gemeinsam
   scheitern, nicht gemeinsam wiederkommen. Eine Ablehnung durch den Host (voll, gesperrt) wird nie wiederholt. In den
   Messungen brauchte kein Gerät einen zweiten Versuch.
3. *Snapshots während eines Ansturms gebündelt:* Solange Beitritte laufen, erfährt der Raum höchstens alle 250 ms
   davon statt bei jedem Beitritt.
4. *Verworfen:* Eine erste Fassung ließ Beitritte gruppenweise nacheinander ein (32 je Gruppe, jede wartete auf ihr
   eigenes Speichern). Gemessen brauchte der Host für 200 Beitritte damit 1,1–1,3 s statt 0,6 s, mit simuliert
   langsamem Speicher (3 s) 45 s; sie wurde ersetzt. Jetzt teilen sich alle laufenden Beitritte das nächste Speichern.
5. *Snapshots verhungerten in großen Räumen:* Ein Snapshot wartet auf das Speichern und wurde verworfen, wenn
   inzwischen eine neuere Änderung kam. Solange ein Raum schneller Änderungen erzeugte, als der Host speichern konnte
   (große Räume haben große Speicherstände), sah niemand etwas. Im Lasttest erreichte bei 300 Spielern in einem von
   zwei Läufen die Buzzer-Frage kein einziges Gerät. Jetzt wird ein Snapshot nur noch ausgelassen, wenn er den zuletzt
   gesendeten wiederholen würde (`test/backend/broadcast_under_load_test.dart`).
6. *Plätze für TVs und Co-Hosts:* Von den Geräten eines Raums bleiben standardmäßig 8 für TVs und Co-Hosts frei;
   Spieler können sie nicht belegen.

**Ansturm: Beitritt (vorher → nachher, je zwei Läufe).** „Vorher“ ist der Beitrittsweg von 1.8.1 ohne die Änderungen
1–5.

| Geräte | beigetreten | Host: erster Socket bis letzter Beitritt | langsamstes Gerät (mit Verbindungsaufbau und Uhrenabgleich) | längste Blockade des Hosts |
| --- | --- | --- | --- | --- |
| 100 | alle → alle | 483 / 266 → **246 / 179** ms | 1412 / 820 → **792 / 591** ms | 100 / 59 → **51 / 34** ms |
| 150 | alle → alle | 432 / 344 → **236 / 227** ms | 1078 / 947 → **636 / 657** ms | 103 / 79 → **68 / 65** ms |
| 200 | alle → alle | 595 / 555 → **369 / 326** ms | 1460 / 1355 → **1042 / 862** ms | 145 / 145 → **114 / 132** ms |
| 300 | alle → alle | 909 / 765 → **591 / 561** ms | 1829 / 1820 → **1337 / 1370** ms | 284 / 274 → **252 / 239** ms |
| 500 | alle → alle | 2139 / 2571 → **1243 / 1298** ms | 3687 / 4001 → **2535 / 3099** ms | 835 / 799 → **675 / 742** ms |

Die beiden Reihen liefen nacheinander, nicht abwechselnd; ein Teil des Unterschieds kann Tagesform des Rechners sein.
Belegt ist: kein Abbruch in beiden Reihen, und die Warteschlange macht den Beitritt nicht langsamer.

**Spiel nach dem Ansturm (1.9.0, je zwei Läufe).**

| Spieler | Snapshot Median | p95 | langsamstes Gerät | Speicher Host | Snapshot-Größe | Buzzer nach Zeitstempel |
| --- | --- | --- | --- | --- | --- | --- |
| 100 | 46 / 40 ms | 59 / 57 ms | 63 / 61 ms | 532 / 500 MB | 33 KB | ja / ja |
| 150 | 77 / 76 ms | 187 / 194 ms | 195 / 201 ms | 501 / 518 MB | 49 KB | ja / ja |
| 200 | 107 / 89 ms | 127 / 129 ms | 136 / 138 ms | 539 / 537 MB | 66 KB | ja / ja |
| 300 | 471 / 440 ms | 694 / 711 ms | 711 / 729 ms | 671 / 571 MB | 101 KB | ja / ja |
| 500 | 1489 / 1560 ms | 2197 / 2184 ms | 2244 / 2226 ms | 1116 / 1120 MB | 167 KB | ja / ja |

**Raum füllt sich (10 Beitritte pro Sekunde, 1.9.0, je zwei Läufe).**

| Spieler | Beitritt Median | langsamster Beitritt | Snapshot Median | p95 | langsamstes Gerät | Speicher Host | Buzzer nach Zeitstempel |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 100 | 239 / 237 ms | 471 / 378 ms | 51 / 52 ms | 104 / 63 ms | 109 / 67 ms | 499 / 496 MB | ja / ja |
| 150 | 243 / 250 ms | 409 / 431 ms | 83 / 97 ms | 140 / 130 ms | 150 / 137 ms | 516 / 454 MB | ja / ja |
| 200 | 246 / 257 ms | 439 / 439 ms | 118 / 91 ms | 217 / 216 ms | 230 / 227 ms | 530 / 535 MB | ja / ja |
| 300 | 287 / 307 ms | 1022 / 1049 ms | 402 / 335 ms | 721 / 2289 ms | 742 / 2307 ms | 677 / 676 MB | ja / ja |
| 500 | **nicht durchgelaufen** (zwei Versuche, jeweils nach 5 Minuten abgebrochen) | | | | | | |

Vor Änderung 5 lagen dieselben Stufen bei 200 Spielern bei p95 1351 / 665 ms und bei 300 Spielern bei 997 / 2429 ms;
in einem der beiden Läufe mit 300 kam die Buzzer-Frage nirgends an.

**Bewertung.**
* Die Buzzer-Reihenfolge folgte in jedem durchgelaufenen Lauf den berechneten Host-Zeitstempeln (Regel 3).
* **Bis 200 Geräte** bleibt der Desktop-Host flüssig (Median um 0,1 s, langsamstes Gerät unter 0,25 s, rund 540 MB).
* **300 Geräte** funktionieren, aber spürbar träger: Median 0,3–0,5 s, einzelne Übertragungen über 2 s.
* **500 Geräte** treten als Ansturm bei und spielen (Median 1,5 s), füllt sich der Raum aber nach und nach, läuft der
  Test nicht durch: Jeder Beitritt schickt den ganzen Spielstand (167 KB) an alle, der Aufwand wächst quadratisch.
  Hier bremst auch der Lastgenerator, weil die 500 simulierten Geräte denselben Rechner belasten; getrennt gemessen
  ist das nicht. Die Einstellung nimmt deshalb **höchstens 300** an (`RoomLimits.maxDevices`).
* Ohne Speichern (`--no-recovery`, so lief #121) bricht der Lasttest bei 300 Geräten im Ansturm mit Speichermangel der
  Prozesse ab: Nichts bremst dann die Übertragungen. Die App speichert immer; der Wert taugt nicht als Vergleich.
* **Standard bleibt 128 auf jeder Plattform.** Gemessen ist nur der Desktop-Host auf einem Rechner ohne Netz. Nicht
  gemessen: Android als Host, das Relay im Container auf einem VPS (dort läuft jeder Snapshot zusätzlich durch das
  Relay), echtes WLAN (bei 200 Geräten gehen pro Übertragung 13 MB über das Funknetz). Die Einstellungen weisen auf
  Geräten, die nicht gemessen wurden, darauf hin, sobald mehr als 128 eingetragen wird.
* Die feste kleine Stufe für CI ist `test/backend/join_stampede_test.dart` (60 Geräte im selben Augenblick): Sie prüft
  Ergebnisse (niemand abgewiesen, kein zweiter Versuch, Buzzer nach Zeitstempel), keine Zeiten, weil Zeitschwellen auf
  geteilten CI-Rechnern nicht stabil wären.

### Snapshots großer Räume verkleinern (#152, Aufgaben 3 bis 5)

**Messaufbau.** Zwei Werkzeuge: `dart run tool/bench/snapshot_parts.dart --questions=20 100 200 300 500` baut mit der
echten Engine einen Raum mit 20 beantworteten Multiple-Choice-Fragen und misst den Snapshot eines Gastes bei der
Auflösung der letzten Frage (Größe je Feld, Kodieren und Dekodieren, Kompression, Upload eines Relay-Hosts);
Rohdaten `docs/benchmarks/snapshot-costs.json`. Dazu der Lasttest wie oben, aber mit `--questions=20` statt 5:
Die bisherigen Messungen spielten nur 5 Fragen und sahen deshalb nicht, was mit der Länge des Spiels wächst.
Rohdaten `load-history-before.json` (Stand vorher), `load-history-step1.json` (Schritt 1 und 2),
`load-history-after.json` und `load-history-after-200.json` (alles). Rechner wie oben, 15.12.2026.

**Befund.** Bei 300 Spielern wog der Snapshot jedes Gastes nach 20 Fragen 467 KB, davon zwei Drittel der
Punkteverlauf (jede Buchung jedes Spielers jeder Frage). Er wuchs mit Spielern × Fragen, und jede Änderung ging an
jedes Gerät. Im Lasttest mit 200 Spielern und 20 Fragen lag p95 bei 5,8 s, eine ganze Frage und die Buzzer-Frage
kamen nirgends an; 300 Spieler liefen nicht durch.

**Änderungen.**
1. *Punkteverlauf nur für die laufende Frage* (`ScoreState.forGuests`): Gäste brauchen ihn nur für das Ergebnis der
   Frage auf der Bühne; die Summen stehen in `byPlayer`. Am Spielende (Schlussauflösung, Protokoll) bekommen sie ihn
   ganz. Kein Protokollwechsel, ältere Clients merken nichts.
2. *Spielerliste als Änderung* (`RosterDelta`): Jeder Beitritt schickte bisher die ganze Liste an alle Geräte.
3. *Nur geänderte Felder* (`GameDelta`): Ein Client, der `snapshotDeltas` meldet (jeder `QuizClient` ab 1.9.0),
   bekommt nur die Felder des Spielstands, die sich seit seinem letzten Stand geändert haben, und setzt sie zusammen.
   Passt eine Änderung nicht, fordert er den ganzen Stand an (`SnapshotResyncRequest`). Ältere Clients bekommen den
   ganzen Spielstand wie bisher.
4. *Fan-out am Relay:* Ein Host im Browser schickt jeden Snapshot über seine eine Verbindung zum Relay, bisher für
   jeden Gast einzeln und als JSON in JSON verpackt. Jetzt schickt er den gemeinsamen Teil einmal
   (`SplicedFrame`, Nachricht `spliced`), das Relay setzt ihn pro Gast mit dessen eigenem Teil zusammen. Ältere
   Relays (ohne `fanout` in der Raum-Nachricht) bekommen weiter ganze Frames.

**Größe und Kosten je Snapshot (vorher → nachher).**

| Spieler | Snapshot bei der Auflösung | ohne Spielerliste | während Antworten eingehen, je Änderung | Upload Relay-Host je Übertragung | Kodieren dafür |
| --- | --- | --- | --- | --- | --- |
| 100 | 154 → **48** KB | 32 KB | 19 KB → **0,9 KB** | 17,5 MB → **48 KB** | 258 → **0,7** ms |
| 200 | 311 → **96** KB | 64 KB | 37 KB → **0,9 KB** | 70 MB → **94 KB** | 1012 → **1,3** ms |
| 300 | 468 → **144** KB | 96 KB | 56 KB → **0,9 KB** | 159 MB → **141 KB** | 2252 → **1,9** ms |
| 500 | 781 → **240** KB | 160 KB | 92 KB → **0,9 KB** | 442 MB → **236 KB** | 6185 → **3,3** ms |

Während Antworten eingehen, ändern sich nur `round` und die Host-Uhrzeit. Ein Relay-Host konnte große Räume vorher
praktisch nicht bedienen: Bei 100 Gästen gingen pro Übertragung 17,5 MB durch seinen Upload.

**Lasttest mit 20 Fragen (Raum füllt sich, 10 Beitritte pro Sekunde).**

| Spieler | | Snapshot Median | p95 | langsamstes Gerät | ganz fehlende Fragen | Buzzer-Drücke angekommen | Speicher Host |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 100 | vorher | 69 ms | 184 ms | 280 ms | 0 | 35 von 100 | 521 MB |
| 100 | nachher | 61 ms | 78 ms | 99 ms | 0 | 38 von 100 | 449 MB |
| 200 | vorher | 308 ms | 5781 ms | 5808 ms | 1 | 0 | 757 MB |
| 200 | nachher (drei Läufe) | 209 / 130 / 179 ms | 3064 / 2741 / 2849 ms | bis 3070 ms | 2 / 2 / 1 | 200 / 0 / 56 | 583 MB |
| 300 | vorher und nachher | läuft nicht durch (ein Spielerprozess bricht nach 5 Minuten ab) | | | | | |

„Buzzer-Drücke angekommen“ zählt, wie viele Geräte vor dem Ende der Buzzer-Frage drückten; jedes Gerät drückt zu
seinem eigenen Host-Zeitpunkt (bis 1,5 s + Index × 10 ms), bei 100 Spielern liegt das zum Teil nach dem Ende. In
jedem Lauf folgte die Reihenfolge den Host-Zeitstempeln (Regel 3).

**Bewertung.**
* Bis 100 Spieler wurde es deutlich ruhiger (p95 184 → 78 ms, langsamstes Gerät 280 → 99 ms).
* Bei 200 Spielern ist der **Host nicht mehr der Engpass**: seine Event-Loop wartete höchstens 72–83 ms, Speichern
  dauerte im Mittel 5 ms. Die simulierten Geräte hingen dagegen bis zu 3 s hinterher: 200 Clients auf einem Rechner
  (in 8 Prozessen, auch mit 20 Prozessen zu je 10) teilen sich die Kerne mit dem Host. Echte Geräte haben je einen
  eigenen Prozessor; gemessen ist das nicht.
* **Offen, nicht geklärt:** In manchen Läufen mit 200 Spielern sah *kein* Gerät eine ganze Frage, auch nicht nach
  ihrem Ende, während der Host sie startete und das Spielende überall ankam. Das trat vorher wie nachher auf (vorher
  einmal, nachher in zwei von vier Läufen), bei 100 Spielern nie, und ließ sich mit einem Mitschnitt nicht
  nachstellen. Der Test `snapshot_delta_test.dart` spielt Runden durch und prüft nach jedem Schritt, dass der
  zusammengesetzte Stand des Geräts genau dem Gast-Snapshot entspricht; die Feld-Änderungen sind also nicht die
  Ursache. Der Lasttest meldet solche Fragen jetzt getrennt (`questionsSeenOnlyClosed`).
* **Standard bleibt 128 Geräte**, die Obergrenze 300 (`RoomLimits.maxDevices`): Über 200 fehlt weiter ein Lauf, der
  durchgeht, und alles Ungemessene von oben (Android-Host, Relay im Container, WLAN) bleibt ungemessen.

**Geprüft und nicht übernommen.**
* *Kompression (`permessage-deflate`):* Der Snapshot bei der Auflösung schrumpft auf ein Neuntel (300 Spieler:
  144 → 16 KB), kostet aber pro Verbindung und Übertragung 0,3 ms (Stufe 1) bzw. 1,1 ms (Stufe 6), bei 300 Geräten
  also 85–330 ms Rechenzeit des Hosts je Übertragung, und eine Verbindung komprimiert für sich. Auf Loopback
  lässt sich der Nutzen nicht messen; mit den Feld-Änderungen sind die häufigen Übertragungen ohnehin unter 1 KB.
  Sinnvoll wäre sie höchstens für die großen Auflösungs-Snapshots über echtes WLAN; dafür zuerst dort messen.
* *Kodieren in einem eigenen Isolate:* Der Spielstand wird einmal pro Übertragung kodiert, 0,4–1,4 ms (100–500
  Spieler); die Kopie in ein Isolate würde ähnlich viel kosten. Die Buzzer-Zeitstempel hängen ohnehin am Client.
* *Dekodieren auf dem Gerät:* 0,5–1,1 ms auf dem Messrechner (Abschnitt 3: ein langsames Android-Gerät ist etwa
  6-mal langsamer). Es setzt den ganzen Spielstand bei jeder Änderung neu zusammen; erst über 300 Spielern wäre ein
  feineres Zusammensetzen ein Thema.

**Horizontal skalieren (Aufgabe 4, bewertet, nicht umgesetzt).**
* *Mehrere Relays:* Ein Raum lebt in einem einzigen Relay-Prozess (Host-Verbindung, Gäste, Medienanfragen). Mehrere
  Instanzen bräuchten eine feste Zuordnung nach Raum-ID im Proxy (die Raum-ID steht in jeder Einladung) und einen
  gemeinsamen Speicher für Selbstlern-Läufe in `/data` (heute eine Datei pro Lauf, nur ein Schreiber). Für die
  Zahl der Räume ist das noch nicht nötig: das Relay leitet nur Frames weiter und kodiert nichts; der Engpass großer
  Räume war der Upload des Hosts, und den behebt das Fan-out.
* *Fan-out-Knoten:* Umgesetzt als Fan-out im bestehenden Relay (Änderung 4); ein eigener Verteiler für LAN-Hosts
  lohnt erst, wenn ein LAN-Host mit echtem WLAN an seiner Sendeleistung scheitert. Antworten und Buzzer gehen weiter
  mit Zeitstempel direkt an die Engine.
* *VPS:* Der Container hat `mem_limit 1g`, `cpus: 2`. Gemessen ist dort nichts (kein Zugang in dieser Messung).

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
(viele Smart-TVs, Chrome vor 119) bekommen automatisch den JavaScript-Build. Für sie ändert sich nichts.
**Berichtigt (#216):** Auch alle Browser auf iPhone und iPad bekommen JavaScript, unabhängig von der Version. Der Lader von
Flutter schließt Apples WebKit fest aus, und Chrome läuft dort ebenfalls auf WebKit.

### Nebenbefund: Ressourcen vom CDN
Der Web-Build lädt **CanvasKit von `www.gstatic.com`** und eine **Roboto-Schrift von `fonts.gstatic.com`**, obwohl
CanvasKit im Paket liegt (Flutter-Standard ohne `--no-web-resources-cdn`). In einem Gäste-WLAN ohne Internet laden
Spieler und TVs den Renderer dann nicht vom Host.

**Geändert (#216):** `tool/bundle_web_client.dart` baut mit `--no-web-resources-cdn`, der Renderer kommt vom Host. Roboto steht
als Schriftfamilie in `pubspec.yaml` (die Datei lag für das PDF schon im Paket); dann lädt Flutter sie nicht mehr von Google.
Nur Ersatzschriften für Zeichen, die in keiner mitgelieferten Schrift stehen (etwa Emojis), kommen weiter von dort.

## 4. Meme-Bilder im WLAN streamen (#211, experimentell)

Ziel: Geräte ohne die Meme-Sets der Party (vor allem iPhones, deren Browser weder 3 GB importieren noch im Speicher
halten können) spielen trotzdem mit. Der LAN-Host gibt einzelne Bilder heraus, sobald ein Spieler sie braucht; das
Gerät lädt die eigene Vorlage und die nächsten 3 Kandidaten fürs Neu-Ziehen schon vor der Runde, in der Abstimmung
die nächsten Memes, und hält alles in einem Platten-Cache (IndexedDB im Browser, Ordner in den Apps) bis zum Ende der
Party.

### Messaufbau
* Host: `tool/bench/meme_stream_host.dart` auf dem Entwicklungs-PC (echter `EmbeddedServer`, gepackter Web-Player
  als WebAssembly), Paket `Unbenanntes-Quiz….quizmo-memes.zip` aus dem Download-Ordner: 855 MB, 5 Sets,
  3.018 Vorlagen (typisch 0,04–0,3 MB, Ausreißer: Dänemark-GIFs bis 48 MB). Einlesen 15 s.
* Spieler gleichzeitig: Chrome (Desktop), WebKit mit iPhone-15- und iPad-Profil (Playwright 1.66, WebKit 2413,
  `tool/bench/meme_stream_player.mjs`), die Beta-App im Android-Emulator (Android 37, x86_64). Alle über Loopback bzw.
  `10.0.2.2`, also ohne echtes WLAN; Netzzeiten sind damit Untergrenzen.
* 3 Runden mit 10 Neu-Ziehungen erlaubt, je Runde 5 × Neu ziehen für alle, Abgabe, Abstimmung über alle Memes.
  Messwerte liefert jedes Gerät selbst (`quizmoMemeStats` im Browser, `quizmo-meme-stats` im Android-Log).

### Ergebnisse (3 Runden)

| Gerät | Start | Bilder vom Host | Daten | Ladezeit je Bild (Median / max) | beim Anzeigen schon da | Speicher |
| --- | --- | --- | --- | --- | --- | --- |
| Chrome Desktop (Wasm) | 1,4 s | 42 | 5,8 MB | 42 / 92 ms | 55 von 57 | JS-Heap ≤ 18 MB |
| WebKit iPad-Profil (Wasm) | 1,1 s | 42 | 6,4 MB | 26 / 80 ms | 52 von 54 | – |
| WebKit iPhone-Profil, Neuladen nach 110 s | 1,7 s (Neuladen 0,9 s) | 42 | 9,5 MB | 25 / 84 ms | 53 von 57 | – |
| Android-App im Emulator | – | 42 | 7,2 MB | 33 / 883 ms | 55 von 57 | PSS 103–153 MB |
| Host (PC, 3.018 Vorlagen) | 15 s Einlesen | – | – | – | – | RSS 519–553 MB |

* Je Runde und Spieler kommen etwa 2–3 MB vom Host; der ganze Abend mit 3 Runden unter 10 MB je Gerät statt 855 MB.
* Wartezeiten (zwei je Gerät, 40–130 ms) gibt es nur beim ersten Meme einer Abstimmung: dessen Vorlage wird erst
  mit dem Abstimmungsbeginn bekannt (keine Vorlage wird früher verraten). Neu-Ziehen ist immer sofort.
* Neuladen (iPhone-Profil) und App-Neustart (Emulator) holen alles bis dahin Geladene aus dem Platten-Cache
  (`fromDisk` 4 bzw. 6, nichts vom Host).
* Schalter aus: die Karte „Dir fehlen Meme-Sets“ mit Download und ZIP-Import kehrt zurück, Geräte ohne Sets
  werden nicht ausgeteilt; Schalter an: alle spielen.
* Host im Hintergrund (Vordergrunddienst, ebenfalls in diesem Paket): der Emulator-Host antwortet nach 90 s im
  Hintergrund mit ausgeschaltetem Bildschirm in 6–8 ms; vorher fror Android die App (Pixel 9a) nach etwa 20 s ein.

### Offen
* Echte Geräte: Pixel als Host, Pad und ein echtes iPhone als Spieler über echtes WLAN (beim Test gesperrt).
* Sehr große GIFs (Dänemark, bis 48 MB) werden wie alle anderen vorgeladen. Seit #216 liegt jedes nur noch einmal statt
  zusätzlich als Base64-Text im Speicher; auf einem iPhone hält der Decoder trotzdem eine eigene Kopie.

## 5. Uhrenabgleich in Serien (#232)

Statt einer Messung alle 10 Sekunden schickt jedes Gerät fünf kurz nacheinander und meldet dem Host nur das Ergebnis.
Winzige Änderungen lösen keinen neuen Spielstand mehr aus. Lasttest auf dem Messrechner
(`dart run tool/bench/load_test.dart --questions=12 100 200`, Rohdaten `sync-before.json` und `sync-after.json`,
je ein Lauf):

| Spieler | Snapshot P50 | Snapshot max. | Spielstände des Hosts | Buzzer-Verspätung P50 / max. |
| --- | --- | --- | --- | --- |
| 100 | 50 → 51 ms | 104 → 79 ms | 1617 → 1331 | 6 / 14 → 6 / 13 ms |
| 200 | 163 → 82 ms | 2931 → 221 ms | 6457 → 2511 | nicht messbar → 5 / 12 ms |

Beim Lauf mit 200 Spielern vorher kam die Buzzer-Frage nicht bei den Geräten an.

**Offen:** Messung auf einem echten Android-Handy und einem iPhone. Dass die erste Antwort das WLAN des Handys weckt, ist
bis dahin eine Annahme; `test/core/sync/probe_series_test.dart` rechnet mit ihr.

### Gemeinsame Freigabe des Buzzers (#231)

Derselbe Lasttest, ein Lauf (`buzzer-release.json`): Vom Start der Frage bis alle Geräte ihre Uhr gemessen und „bereit“
gemeldet haben, dauert es mit 100 Spielern 327 ms und mit 200 Spielern 674 ms; keines fehlte. Danach kommen 1,5 s Vorlauf.
Snapshot höchstens 73 bzw. 207 ms, Buzzer-Verspätung P50 / max. 6 / 14 ms.

## 6. Technische Protokolle der Geräte (#227)

`dart run tool/bench/load_test.dart 100 200`, mit und ohne `--no-logs`, je zwei Läufe, Host und Spieler auf demselben
Rechner, 30.12.2026. Jeder simulierte Spieler führt ein eigenes Protokoll; eingesammelt wird nach der letzten Frage.

| Spieler | Snapshot Median (mit / ohne) | langsamstes Gerät (mit / ohne) | Buzzer nach Zeitstempel | alle Protokolle beim Host |
| --- | --- | --- | --- | --- |
| 100 | 26, 29 / 25, 24 ms | 62, 53 / 66, 62 ms | ja / ja | 77 ms (2.300 Einträge) |
| 200 | 46, 49 / 49, 45 ms | 63, 66 / 64, 65 ms | ja / ja | 124 ms (4.600 Einträge) |

Kein messbarer Unterschied im Spiel. Die Protokolle sind hier kurz (23 Einträge je Gerät); ein langes Spiel im echten
WLAN ist nicht gemessen.

## 7. Persönliche Spielstände der Meme-Party (#216)

Bis 1.10 bekam jeder Spieler einer Meme-Party mit jeder Bewertung den ganzen Spielstand. Jetzt merkt sich der Host je
Verbindung, was das Gerät hat, und schickt nur den Unterschied, auch innerhalb des Feldes `meme`. Einmaliger Lauf am
30.12.2026 im Test (`SocketHub` ohne Netz, 8 Spieler, 300 Vorlagen, jeder bewertet jedes Meme), Summe je Gerät:

| Gespielte Runden | nur Änderungen | Feld `meme` immer ganz | Median je Nachricht |
| --- | --- | --- | --- |
| 1 | 40 KB | 155 KB | 354 / 2.188 B |
| 2 | 85 KB | 530 KB | 356 / 2.640 B |
| 3 | 133 KB | 1.130 KB | 356 / 5.451 B |

Die Vergleichsspalte ist ein Gerät, das nur ganze Felder versteht; der frühere Stand lag darüber. Eine Nachricht wächst
nicht mehr mit der Länge des Abends. **Offen:** Wirkung auf einem echten iPhone, vor allem beim Speicher mit großen GIFs.

## 8. Lange Spiele: der Host wird langsamer (#258)

Gemeldet aus einem echten Spiel (45 Minuten, 6 Geräte, Host auf Android): Das Wiederverbinden dauerte am Anfang 30–40 ms,
später 200–250 ms.

**Ursache:** Was der Host sendet, wartet auf das Speichern, und jedes Speichern baute den ganzen Verlauf neu auf: JSON
aller gespielten Runden, Prüfsumme, dann alles noch einmal als Text im Umschlag. Beim Jeopardy kommt mit jeder
Buzzer-Wertung das Spielfeld von davor und danach dazu (für das Zurücknehmen). **Änderung:** Fertige Runden und
Korrekturen werden einmal kodiert und danach nur angehängt. Das Format der Datei bleibt gleich.

`tool/bench/long_game.dart --jeopardy --questions=30` (echter `EmbeddedServer`, 6 Clients, Datei-Speicher, 2 Wertungen je
Frage), Median, 01.01.2027, Desktop-PC (`docs/benchmarks/long-game-before.json`, `long-game-after.json`):

| Gespielte Fragen | Spielstand | Kodieren | Speichern | Wieder im Spiel |
| --- | --- | --- | --- | --- |
| 0 | 5 KB | 0,5 → 0,44 ms | 2,71 → 2,73 ms | 9,04 → 9,37 ms |
| 10 | 67 KB | 3,82 → 0,83 ms | 8,32 → 3,18 ms | 14,96 → 8,69 ms |
| 20 | 115 KB | 6,72 → 1,22 ms | 10,37 → 3,79 ms | 17,4 → 9,7 ms |
| 30 | 177 KB | 9,41 → 1,65 ms | 12,6 → 4,35 ms | 23,77 → 9,4 ms |

Nebenbei gefunden: Spielstand, Gäste-Ansichten, Co-Host und TV-Vorschau bauten Mediendaten auf, die sie danach wegwarfen.
Die TV-Vorschau las, kodierte und prüfte das Bild der laufenden Frage bei jeder Änderung neu (400 KB aus einer Datei: 9 ms → 0,07 ms).

**Offen:** Auf einem Android-Gerät ist das nicht nachgemessen; dort ist alles um ein Vielfaches langsamer. Ob das längere
Warten vor dem Buzzer (bis 1,3 s) auch daher kam oder von den Geräten, zeigt erst das nächste lange Spiel.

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
* **Große Räume (#152):** Seit 1.9.0 gehen nur Änderungen über die Leitung („Snapshots großer Räume verkleinern“).
  Offen: Räume über 200 Geräte mit echten Geräten messen, die sporadisch ganz fehlende Frage bei 200 simulierten
  Spielern klären, Kompression über echtes WLAN bewerten, Gegendruck je Verbindung. Die Grafiken zu Abschnitt 2 zeigen
  noch die Stufen von #121.

## Zusammenfassung

| Thema | Ergebnis |
| --- | --- |
| Bibliotheken laden (600 MB Memes) | 10,7 s → 1,1 s |
| Kleine Änderung speichern | 5,8 s → 0,09 s |
| 52 Quizze speichern | 151 s → 3,7 s |
| Host mit 120 Spielern, langsamstes Gerät | 6,8 s → 57 ms |
| Host-Speicher bei 120 Spielern | 2,7 GB → 472 MB |
| Raumgrenze (Desktop-Host, Loopback) | fest 128 → einstellbar bis 300; flüssig bis 200 |
| Snapshot je Gast nach 20 Fragen, 300 Spieler | 467 KB → 144 KB; während Antworten eingehen 56 KB → 0,9 KB |
| Upload eines Relay-Hosts je Übertragung, 300 Gäste | 159 MB → 141 KB |
| 200 Geräte treten im selben Augenblick bei | kein Abbruch, Host fertig nach 0,3–0,4 s |
| Web-Player als Wasm (umgestellt), langsames Android (6x) | Spieler-Frames im Budget 70 % → 89 %, Liste 56 → 101 Bilder/s, Start im LAN −19 % |
| Spielstand kodieren nach 30 Jeopardy-Fragen | 9,41 ms → 1,65 ms |
| Spielstände einer Meme-Party je Gerät, 8 Spieler, 3 Runden | 1.130 KB → 133 KB |
| Meme-Party ohne Sets (Streaming, 855 MB-Paket, 3 Runden) | < 10 MB je Gerät statt 855 MB, ~96 % der Bilder beim Anzeigen schon da |
