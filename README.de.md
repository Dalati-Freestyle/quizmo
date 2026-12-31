# Quizmo

[English](README.md) · **Deutsch**

Quizmo macht aus dem Wohnzimmer eine Quizshow. Ein Gerät leitet das Quiz,
alle anderen spielen im Browser auf dem Handy mit, und ein Fernseher zeigt,
was gerade passiert. Das läuft im eigenen WLAN ohne Internet und ohne
Konten, oder übers Internet unter einer eigenen Domain.

<p align="center">
  <img src="docs/images/tv-stage.png" alt="TV-Bühne: eine Multiple-Choice-Frage mit Timer und Teamstand" width="70%">
  <img src="docs/images/player-phone.png" alt="Spieleransicht auf dem Handy: dieselbe Frage mit ihren Antworten" width="18%">
</p>

[**Neueste Version herunterladen**](https://github.com/Dalati-Freestyle/quizmo/releases/latest)
· [Loslegen](#loslegen) · [Was Quizmo kann](#was-quizmo-kann)
· [Neuigkeiten](#neuigkeiten)

Die Bilder zeigen die englische Oberfläche; die App gibt es auf Deutsch und
Englisch.

## So sieht es aus

| | |
| --- | --- |
| <img src="docs/images/tv-lobby.png" alt="TV-Lobby mit QR-Code und Adresse zum Beitreten"> | <img src="docs/images/host-dashboard.png" alt="Host-Dashboard: laufende Runde mit eingehenden Antworten, Fragenliste, Rangliste und Spieler"> |
| **TV-Lobby.** Spieler scannen den Code oder tippen die Adresse ein. | **Host-Dashboard.** Fragen starten, Antworten eintreffen sehen, Lösung aufdecken. |
| <img src="docs/images/editor.png" alt="Quiz-Editor mit Quizdetails, Teams, Fragen, Tabellenimport, Folien und Aussehen"> | <img src="docs/images/meme-party-tv.png" alt="Meme-Party auf dem Fernseher: ein beschriftetes Meme wird bewertet"> |
| **Editor.** Das eigene Quiz bauen: Fragen, Teams, Folien, Aussehen. | **Meme-Party.** Alle beschriften ein Bild, der Raum bewertet die Ergebnisse. |

<p align="center">
  <img src="docs/images/meme-party-player.png" alt="Meme-Party auf dem Handy: eine Vorlage beschriften" width="22%">
</p>

Die Bilder sind aus der App selbst gerendert; die Katze ist ein gezeichneter
Platzhalter für eigene Meme-Vorlagen, die Quizmo nicht mitliefert.

## Was Quizmo kann

**Sechs Spielformate**

* **Standard:** Frage für Frage, Lösungen nach jeder Frage oder erst am Ende.
* **Jeopardy:** ein Brett aus Kategorien und Punkten, mit Daily Double und Stehlen.
* **Pokerchips:** Teams setzen vor jeder Antwort Chips auf die Frage.
* **Biggest Snowflake:** es gibt keine richtige Antwort; die seltenste Antwort gewinnt.
* **Knock-out:** alle starten mit Leben, ein Fehler kostet eines.
* **Meme-Party:** ganz ohne Fragen; die Spieler beschriften Meme-Vorlagen und bewerten die Memes der anderen.

**Viele Fragearten**

Multiple Choice (eine oder mehrere richtige Antworten), Wahr/Falsch, Buzzer,
Freitext, Schätzen, Reihenfolge, Zuordnen, einen Ort auf der Karte finden,
eine Stelle im Bild markieren und Kreativaufgaben (etwas zeichnen oder ein
Foto machen; die Spielleitung oder die Spieler küren das Beste). Fragen und
Lösungen können Bilder, Audio, Videodateien, YouTube-Videos, Code und Karten
enthalten.

**Für den Abend**

* Ein Aufwärmspiel in der Lobby: Wer drückt nach dem Signal am schnellsten?
* Einzeln oder in Teams spielen; Teammitglieder sehen die Eingaben der anderen, sprechen sich im eigenen Team-Chat ab und geben gemeinsam eine Antwort ab. Teams lassen sich auslosen.
* Ein eigenes Bild neben dem Namen, auf den Handys und auf dem Fernseher.
* Joker (zum Beispiel doppelte Punkte, weniger Antworten, mehr Zeit, die anderen Teams befragen), Hinweise, die Punkte kosten, und Bilder, die Schritt für Schritt aufgedeckt werden.
* Folien zwischen den Fragen für Pausen, Kategorien oder Ansagen.
* Chat und Emoji-Reaktionen, die die Spielleitung abschalten kann.
* Zehn Styles, von der Zirkusbühne bis Arcade oder Comic, dunkel oder hell, dazu pro Quiz ein eigenes Logo, eigene Farben und Schrift. Teamfarben für Farbfehlsichtige.
* Ein zweites Handy dient der Spielleitung als Fernbedienung, und ein Autopilot kann ein Quiz allein durchspielen.
* Am Ende: Auszeichnungen für die besten Momente, Rangliste, Punkteverlauf und das Spielprotokoll als PDF.

**Rund ums Quiz**

* Ein Editor für jedes Format und jede Frageart, mit Rückgängig, Versionsverlauf, Qualitätsprüfung und einer Vorschau, die das Quiz mit simulierten Spielern durchspielt.
* Ein Fragenpool, der alle selbst geschriebenen Fragen sammelt, mit Tags und Schwierigkeit; daraus lässt sich ein Zufallsquiz ziehen.
* Statistik pro Frage nach echten Spielen (wie oft richtig beantwortet, wie lange es dauerte).
* Ein Quiz gemeinsam mit anderen im Browser bearbeiten.
* Ein Meme-Ersteller für zwischendurch: eine Vorlage oder ein eigenes Bild beschriften, zuschneiden, speichern oder teilen.
* Selbstlernmodus: ein Quiz mit Frist auf dem eigenen Server veröffentlichen; alle spielen, wann sie Zeit haben.
* Ein Quiz von einem KI-Assistenten schreiben lassen: Quizmo liefert eine Anleitung mit, die ihm das Dateiformat beibringt ([Deutsch](docs/ai-quiz-guide.md), [Englisch](docs/ai-quiz-guide.en.md)).
* Ein Quiz ist eine einzelne `*.quizmo.json`-Datei mit allen Medien darin, leicht zu teilen und zu sichern. Die Apps schicken ein Quiz oder die ganze Bibliothek auch direkt an ein anderes Gerät im WLAN.

**Faire Buzzer.** Der Buzzer geht auf allen Geräten im selben Moment auf, und es
zählt, wann du drückst, nicht wann das bei der Spielleitung ankommt. Dafür misst
Quizmo laufend Uhr und Netzwerkverzögerung jedes Geräts; es gewinnt der
schnellste Finger und nicht, wer am nächsten am Router sitzt. Drücken zwei im
selben Moment, entscheidet ein kurzes Duell.

## Loslegen

### 1. Herunterladen

Die Dateien gibt es bei der [neuesten Version](https://github.com/Dalati-Freestyle/quizmo/releases/latest):

| Vorhaben | Download | Hinweise |
| --- | --- | --- |
| Auf **Windows** leiten oder mitspielen | `quizmo-…-windows-x64-setup.exe` (Installer) oder `…-windows-x64-portable.zip` | Der Installer ist nicht signiert, SmartScreen kann deshalb warnen. |
| Auf **Android** leiten oder mitspielen | `quizmo-…-android.apk` | Selbst signiert; Android fragt einmal, ob die Installation erlaubt ist. |
| Einen eigenen **Server** betreiben (Docker) | `quizmo-…-docker-deploy.zip`, dazu das Image aus der Registry oder `…-docker-linux-amd64.tar.gz` | Für Spiele übers Internet, siehe [Selbst hosten](#selbst-hosten). |

Spieler und Fernseher brauchen **keinen Download**: ein Browser genügt.
Installierte Apps suchen selbst nach Updates. Für macOS, iOS und
Linux-Desktops gibt es keine fertigen Builds; diese Geräte spielen im
Browser mit ([alle Plattformen](docs/platforms-and-modes.md#platforms),
englisch).

### 2. Leiten

1. Quizmo öffnen und **Quiz veranstalten** wählen.
2. Ein Quiz aus der Bibliothek wählen (drei Beispielquizze sind dabei) und das Hosten starten.
3. Im Bereich **Server** **Lokales Netz** wählen und den Server starten. Er zeigt die Adresse und QR-Codes für Spieler und Fernseher.
4. Wenn alle da sind: **Quiz starten** und die erste Frage starten. Nach der letzten Frage zeigt **Quiz abschließen** die Abschlussseite.

Vor der ersten Frage findet der optionale
[Technikcheck](docs/hosting-guide.md#tech-check-before-the-game)
Verbindungsprobleme. Alles Weitere für die Spielleitung steht im
[Hosting-Guide](docs/hosting-guide.md) (englisch). Vor dem Hosten zeigt die
[Qualitätsprüfung](docs/quality-check.md) im Editor fehlende Lösungen,
doppelte Antworten und andere Fehler (englisch).

### 3. Mitspielen

Den QR-Code scannen oder die Adresse des Hosts (zum Beispiel
`http://192.168.1.42:8080`) in einem beliebigen Browser im selben WLAN
öffnen, einen Namen eingeben und ein Team wählen oder anlegen. Die App
findet Spiele im WLAN von selbst. Nach dem Neuladen der Seite ist man weiter
im Spiel.

### 4. Fernseher

Die Adresse mit `/tv` am Ende (`http://192.168.1.42:8080/tv`) im Browser
eines Smart-TVs, eines Streaming-Sticks oder eines Laptops am großen
Bildschirm öffnen. Der Fernseher schaut nur zu: Lobby mit Beitrittscode,
Fragen, Timer, Rangliste und Abschlussseite.

### Eigene Quizze

Im Editor erstellen, eine `*.quizmo.json`-Datei importieren, Fragen aus einer
CSV- oder Excel-Tabelle übernehmen ([Tabellenimport](docs/table-import.md), englisch)
oder von einem KI-Assistenten schreiben lassen (Einstellungen → „Quiz mit KI erstellen“).

## Selbst hosten

Für Spiele mit Leuten außerhalb des eigenen WLANs läuft der Quizmo-Server
unter einer eigenen Domain. Die Spielleitung spielt dann im Browser unter
`https://deine-domain` oder in der installierten App (**Eigener Server** statt
**Lokales Netz** wählen) und teilt einen Einladungslink; Spieler und
Fernseher treten darüber im Browser bei. Auf Wunsch ist das Spiel
Ende-zu-Ende-verschlüsselt (experimentell). Die folgenden Anleitungen sind
englisch.

* [Internet-Hosting](docs/internet-hosting.md): Domain, Docker-Einrichtung, Sitzungsdauer, Sicherheit.
* [Deployment einer Version](deploy/README.md): die Dateien des Deployment-ZIPs, private Server, Meme-Sets auf dem Server.
* [Hosting-Guide](docs/hosting-guide.md): ein Spiel leiten, Sitzungszugang und Moderation, Berichte, Wiederherstellung nach einem Absturz, manuelle Korrekturen.
* [Plattformen, LAN- und Internetmodus, Daten und Grenzen](docs/platforms-and-modes.md): was wo läuft, worin sich die beiden Modi unterscheiden, wo die Daten liegen.
* [Home Assistant](docs/home-assistant.md): Licht und Geräte auf das Spiel reagieren lassen.

## Für Entwickler

Quizmo ist eine Flutter-App (Dart 3); die Host-App bringt ihren eigenen
HTTP- und WebSocket-Server mit und liefert den Web-Player an ihre Gäste aus.

```powershell
flutter pub get
dart run tool/bundle_web_client.dart   # packt den Web-Player in den Host
flutter run -d windows
flutter analyze
flutter test
```

* [Developer Guide](docs/developer-guide.md) (englisch): Architektur, Ordnerstruktur, Start aus dem Quellcode, Releases, Netzwerkvertrag, Quizmo erweitern.
* [AGENTS.md](AGENTS.md): die verbindlichen Regeln der Codebasis.
* [Quiz-Dateiformat](docs/quiz-file-format.md) und [Fragetypen und Medien](docs/question-types-and-media.md).
* [Performance und Lasttests](docs/performance.md), [Barrierefreiheits-Audit](docs/accessibility-audit.md).
* KI-Anleitungen: Quizdateien ([Deutsch](docs/ai-quiz-guide.md), [Englisch](docs/ai-quiz-guide.en.md)), Meme-Vorlagen taggen ([Deutsch](docs/ai-meme-guide.md), [Englisch](docs/ai-meme-guide.en.md)).

## Neuigkeiten

Jede Version erscheint mit ihren Patchnotes auf der
[Releases-Seite](https://github.com/Dalati-Freestyle/quizmo/releases). Die
Patchnotes liegen außerdem im Ordner `release-notes/` des Repositorys.
