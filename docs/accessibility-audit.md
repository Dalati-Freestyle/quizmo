# Barrierefreiheit: Audit und Stand (Ticket #12)

Stand: Quizmo 1.8.0. Dieses Dokument behauptet keine vollständige Prüfung oder Zertifizierung nach einem Standard
(WCAG, BITV). Es hält fest, was geprüft wurde, was behoben ist und was offen bleibt.

## Vorgehen

1. Code-Durchsicht aller Kernabläufe (Beitritt, Antworten pro Fragetyp, Buzzer, Auflösung, Endseite, Host-Steuerung,
   Editor) auf Tastaturbedienung, Semantik, Farbe als einziges Signal, Drag-and-drop und Live-Ansagen.
2. Bestehende automatische Prüfungen gesichtet: große Systemschrift (`player_answer_layout_test.dart`, Textfaktor 1,5
   auf 320×640 und 740×360), Semantik von Verbindungsstatus, Buzzer, Medien und Countdown.
3. Neue Tests für die behobenen Befunde: `test/presentation/accessibility_test.dart`,
   `test/presentation/revealed_solution_test.dart`, `test/presentation/settings/vibration_settings_test.dart`.

## Befunde

| # | Bereich | Befund | Stand |
|---|---------|--------|-------|
| 1 | Buzzer (Spieler) | Nur per Zeiger (`Listener.onPointerDown`) auslösbar. Tastatur (Tab, Leertaste/Enter) und die Aktivierung eines Screenreaders lösten nichts aus; der Status („Gesperrt“, „Position 2“) war nur sichtbar, nicht vorlesbar. | Behoben: Fokus mit sichtbarem Ring, Leertaste/Enter, Screenreader-Aktion; Status als Semantik-Wert. Die Zeiger-Auslösung bleibt unverändert (Latenz). |
| 2 | Multiple Choice (Spieler) | Gewählte Option nur optisch (Rahmen, Symbol); Screenreader erfuhren den Auswahlstatus nicht. Eine falsch gewählte Option zeigte nach der Auflösung dasselbe Symbol wie „gewählt“. | Behoben: `selected`-Semantik, „Richtig“/„Falsch“ als Wert, eigenes Symbol (✗) für falsch gewählt. |
| 3 | Auflösung (Spieler, TV) | Lösung und Antworten im gleichen Stil, richtig/falsch nur als Text beim manuellen Bewerten. | Behoben mit #56: Lösungsbox, Symbol pro Antwort mit Tooltip und Screenreader-Text. |
| 4 | Spieler-Panel (Host) | Online/Offline nur als grüner bzw. grauer Punkt. | Behoben: Symbol (WLAN / WLAN aus) zusätzlich zur Farbe; der Text darunter nennt den Zustand. |
| 5 | Editor, Fragenliste | Reihenfolge nur per Ziehen am Griff. | Behoben: Knöpfe „Nach oben“ / „Nach unten“ je Frage. |
| 6 | Admin-Ansicht anpassen | Bereiche nur per Ziehen umsortierbar. | Behoben: Knöpfe „nach vorne“ / „nach hinten“ je Bereich. |
| 7 | Sortieren / Zuordnen (Spieler) | Geprüft: Sortieren hat Pfeil-Knöpfe mit Beschriftung, Zuordnen arbeitet mit Auswahlmenüs, beides ohne Drag-and-drop. | Kein Handlungsbedarf. |
| 8 | Verbindungsstatus, Abgabestatus, Teamantwort, Hinweise | Geprüft: `liveRegion`-Semantik vorhanden, Symbol plus Text. | Kein Handlungsbedarf. |
| 9 | Countdown | Geprüft: wird erst in der dringenden Phase als Live-Region angesagt, sonst nicht bei jeder Sekunde. | Kein Handlungsbedarf. |
| 10 | Große Schrift | Kernabläufe mit Textfaktor 1,5 automatisch geprüft (keine Überläufe, Absenden erreichbar). Der Buzzer bleibt durch das Dock (#58) immer sichtbar. | Abgedeckt durch Tests. |
| 11 | Vibration | „Du bist dran“ war im Browser kaum spürbar und scheiterte still. | Behoben mit #84 (Stärke, Rückmeldung bei Fehlern). |
| 12 | Jeopardy-Brett im Editor | Fragen werden per Ziehen zwischen Zellen getauscht. | Offen: eine Tastatur-Alternative („Verschieben nach …“) fehlt noch. Nur im Editor des Spielleiters relevant. |
| 13 | TV | Reine Anzeige ohne Bedienung; Text ≥ 22 px, Lösungen mit Symbolen. | Kein Handlungsbedarf für Bedienung. Teamfarben auf dem TV: als Fläche mit Schrift in Schwarz oder Weiß nach Helligkeit, siehe 14. |
| 14 | Kontraste | Material-3-Farbschema mit hellem und dunklem Modus; einzelne Akzentfarben (Teamfarben, Grün für „richtig“) wurden nicht gegen 4,5:1 gemessen. | Gemessen (1.8.0): alle 16 Teamfarben erreichen als Markierung (Punkt, Balken, Rahmen) mindestens 3:1 auf den dunklen Flächen und auf der hellen Seite; Orange und Ocker wurden dafür abgedunkelt. Schrift auf einer Teamfarbe wählt Schwarz oder Weiß nach Helligkeit. Die Farbrollen des Designs (`quizmo_theme.dart`) sind als Paare mit mindestens 4,5:1 für Text festgelegt; Fehler sind rosé, damit sie nicht mit dem roten Akzent verwechselt werden. Nicht gemessen: jede einzelne Stelle im gerenderten Bild. |
| 15 | Stelle auf Bild (#99) | Antippen eines Punkts auf dem Bild ist eine reine Zeiger-Bedienung. | Umgesetzt: Rasterfeld-Auswahl (5 × 5, A1 = oben links) als Tastatur- und Screenreader-Weg; Markierungen tragen Name und Rasterfeld als Semantik; Zielbereiche haben Umriss und Füllung, nicht nur Farbe. Im Editor setzen Knöpfe und Schieberegler die Bereiche, Antippen ist optional. |
| 16 | Reaktionen und Chat (#106, #112) | Neue Bedienelemente im Spieler. | Umgesetzt: Reaktionen sind Knöpfe mit Tooltip/Screenreader-Text („Reaktion 👏 senden“), gesperrte Knöpfe grau und inaktiv; der Chat ist per Knopf ein- und ausblendbar, neue Nachrichten anderer werden dem Screenreader angesagt, ein pausierter Chat sagt es im Eingabefeld. Nach dem Senden bleibt der Fokus im Eingabefeld (#130, #133); Links sind unterstrichen, als „Link …“ angesagt und öffnen erst nach einer Rückfrage mit der vollen Adresse. Die Höhe der Nachrichtenliste (#134) lässt sich ziehen, mit den Knöpfen „Chat kleiner“/„Chat größer“ und per Screenreader-Aktion Erhöhen/Verringern ändern. Auf dem TV steigen Reaktionen nur bei „Bewegung reduzieren“ nicht auf, sie blenden dann nur aus. Seit 1.8.1 sehen auch Spieler die Reaktionen (#131): reine Dekoration (kein Tippziel, für Screenreader ausgeblendet) in einem schmalen Streifen am rechten Rand; bei „Bewegung reduzieren“ ersetzt ein ruhiger Zähler mit Screenreader-Text die Animation; in den Einstellungen abschaltbar. |
| 17 | Co-Host-Fernbedienung (#98) | Neue Seite fürs Handy. | Umgesetzt: große beschriftete Knöpfe (56 px) unten in der Daumenzone, Bewertung mit Symbol plus Tooltip („Richtig“/„Falsch“), Status als Text. |
| 18 | Kreativaufgabe (#101) | Zeichnen ist reine Zeigerbedienung. | Umgesetzt: „Oder Text statt Bild“ als Tastatur- und Screenreader-Weg; Werkzeuge sind beschriftete Knöpfe; Abstimmung über beschriftete Knöpfe, die eigene Stimme ist mit Rahmen und Text („Deine Stimme“) markiert. |
| 19 | Eigenes Erscheinungsbild (#97) | Quizze können Hintergrund- und Akzentfarbe setzen; Text muss lesbar bleiben, Teamfarben unterscheidbar. | Umgesetzt: Textfarbe wählt Quizmo selbst (Schwarz oder Weiß, mindestens 4,5:1 auf jedem Hintergrund); der Editor warnt bei Akzent unter 3:1 und bei Teamfarben unter 1,5:1 zum Hintergrund (Warnung, kein Hindernis). Farbfelder tragen Namen als Tooltip/Screenreader-Text, die Auswahl ist mit Haken markiert; Farben lassen sich auch als Hex-Wert eintippen. |
| 20 | Meme-Party (#116) | Textfelder aufziehen und Zusatztexte verschieben sind Zeigerbedienung; Bewertung mit drei Knöpfen. | Umgesetzt: Textfelder haben Eingabefelder in Prozent und Pfeil-Knöpfe, Zusatztexte Pfeil- und Größenknöpfe; Bewertungen sind beschriftete Knöpfe (Symbol + Text), die gewählte ist mit Haken und `selected`-Semantik markiert, nicht nur farbig; Memes tragen ihre Texte als Screenreader-Beschreibung. Duplikatgruppen und Textfeld-Konflikte zeigen die Wahl mit Rahmen und Text/Symbol. Die Vorlagen-Bewertung (gut/schlecht) sind beschriftete Auswahl-Chips mit `selected`-Semantik; die Vorlagen-Ansicht des Hosts nennt gut/schlecht/Feldvorschläge als Zahlen mit Symbolen und als Screenreader-Satz; Filter sind beschriftete Chips. Der Speichern-Knopf jedes Memes hat einen Tooltip/Screenreader-Namen („Als Bild speichern“). Seit 1.8.1: „Neu ziehen“ sitzt als beschrifteter Knopf auf dem Bild (#145); Vorlagen-Felder werden per Knopf „Textfeld entfernen“ entfernt und per Chip wiederhergestellt, eigene Felder haben neben dem Ziehgriff (Zeiger) die Knöpfe Schmaler/Breiter/Niedriger/Höher (#140); eine Bewertung zeigt sofort „wird gesendet“/„ist angekommen“ als Text, eine zu späte meldet sich per Snackbar (#137). |
| 21 | Zirkus-Design (1.8.0) | Neue Schmuckelemente (Sonnenstrahlen, Glühbirnen, Markise, Ticket, Lunte) und Animationen (Trommelwirbel bei der Auflösung, Lauflicht, Scheinwerfer, goldener Schein beim ersten Buzzer). | Umgesetzt: Schmuck ist für Screenreader ausgeblendet und trägt keine Information; die Lunte steht immer neben der Zahl. Keine Animation läuft endlos, alle entfallen bei „Bewegung reduzieren“. Der Buzzer-Schein ist ein einzelnes Ausblenden, kein Blitzen. „Du bist dran“ ist gold statt rot und weiterhin mit Symbol und Text. |
| 22 | Vibration bei Antworten (1.8.0) | Eigene Muster für „Antwort eingeloggt“, „richtig“ und „falsch“. | Umgesetzt: zusätzlich zu Symbol, Farbe und Text, mit der Stärke aus den Einstellungen („Aus“ heißt keine); Fehler dabei werden nicht gemeldet, weil das Signal nur ergänzt. |
| 23 | TV-Töne (1.8.0) | Kurze Töne bei Fragestart, den letzten fünf Sekunden, Auflösung, erstem Buzzer und Sieg. | Umgesetzt: abschaltbar durch den Spielleiter („TV-Töne“), folgen der Lautstärke des TVs, jede Information steht auch auf dem Bildschirm. Die Wiedergabe auf echten Geräten ist nicht geprüft. |
| 24 | Verbindungsaufbau (#132) | Ein langer Verbindungsversuch war nur ein drehender Kreis. | Umgesetzt: Nach 8 s erscheint ein Hinweis als Live-Region mit der versuchten Adresse und einer Prüfliste (Adresse, WLAN, VPN/Firewall, andere Adresse/QR); ein erster Versuch endet nach spätestens 30 s mit einer Textmeldung, was zu prüfen ist; „Beitreten“ ist dann der neue Versuch. |
| 25 | Mitspielende (#142) | Neue Liste auf dem Spielergerät. | Umgesetzt: Der Schalter (App-Leiste bzw. Textknopf in der Vorschau) hat Tooltip und Zahl; die Liste ist standardmäßig aus, nach Teams gruppiert, Online-Status als Symbol (gefüllt/leer), Kursivschrift und Screenreader-Text („…, nicht verbunden“), nie nur farbig. |
| 26 | Nächstes Quiz in der Lobby (#141, #143) | Neuer Ablauf beim Host, neue Gesamtwertung. | Umgesetzt: Knopf mit Tooltip in der App-Leiste und beschrifteter Knopf im Ende-Banner; ein laufendes Quiz fragt vor dem Wechsel nach. Die Gesamtwertung ist eine Textliste (Platz, Name, Punkte) mit erklärender Zeile; der eigene Eintrag ist fett, nicht nur farbig. |
| 27 | Vorlagen-Feedback (#140) | Neue Seite in der Meme-Bibliothek. | Umgesetzt: Zahlen als Text mit Symbol (gut/schlecht/Prozent/Vorschläge), Auswahl über beschriftete Kontrollkästchen, Auswahl zusätzlich als Rahmen und als Zähler „n ausgewählt“; alle Aktionen sind beschriftete Knöpfe, Entfernen fragt nach. |

## Manuelle Prüfung (Checkliste)

Diese Schritte sind noch **nicht** dokumentiert durchgeführt worden und sollten vor einem Release einmal gemacht werden:

- Tastatur (Desktop-Browser): Beitreten (Name, Team, Beitreten), jede Frageart beantworten, Buzzer mit Leertaste,
  Endseite und PDF-Download. Fokus muss sichtbar sein und in logischer Reihenfolge laufen.
- Screenreader (TalkBack auf Android, VoiceOver auf iOS/macOS, NVDA unter Windows): dieselben Abläufe; Buzzer-Status,
  gewählte Antwort, Auflösung (Lösung, eigene Antwort richtig/falsch) und „Du bist dran“ müssen verständlich sein.
- Systemschrift auf 200 % (Android) bzw. größte Textgröße (iOS): Beitritt, Antworten, Auflösung, Endseite.
- Host: Runde starten, auflösen, bewerten, Beitrittsanfrage zulassen, Teams verwalten – nur mit Tastatur.
