# Entwurf: Medien über den Server, Ende-zu-Ende verschlüsselt (#228)

Stand: 29.12.2026, freigegeben mit QR-Codes statt einer öffentlichen Seite. Entscheidungen stehen in Abschnitt 10,
die Schritte der Umsetzung in Abschnitt 12.

## 1. Kurzfassung

* In Internet-Spielen bekommen Geräte ohne Meme-Sets einzelne Bilder über den Server. Der Server sieht dabei nur
  verschlüsselte Blöcke unter zufälligen Kennungen.
* Die festen Meme-Sets liegen genauso verschlüsselt auf dem Server. Ihren Schlüssel haben nur Geräte, die einzeln
  freigeschaltet wurden (Abschnitt 9).
* **Bilder allein zu verschlüsseln reicht nicht.** Die Spielnachrichten laufen heute lesbar durch das Relay, und darin
  stehen Set-Namen, Textfelder und die SHA-256-Kennungen der Vorlagen. Würden auch die Bildschlüssel dort mitlaufen,
  wäre alles umsonst. Deshalb wird der ganze Nachrichtenweg zwischen Host und Gästen versiegelt.
* **Der Schlüssel steht in keinem Link.** Hinter `#` gäbe der Browser ihn bei der Google-Anmeldung an Googles Seite
  weiter (gemessen, Abschnitt 5). Er kommt stattdessen als QR-Code, den nur Quizmo liest: als Screenshot eingefügt, als Bild
  ausgewählt oder fotografiert. Der Proxy bleibt unverändert.
* **Nur Internet-Räume über einen Server werden versiegelt.** Im lokalen Netz bleibt alles, wie es ist, auch mit einem
  Android-Gerät als Host. Dort gibt es keinen Server dazwischen.

## 2. Was heute offen liegt

| Stelle | Heute | Folge |
| --- | --- | --- |
| Spielnachrichten (`InternetServer`) | Das Relay entpackt jede Nachricht als Text | Wer den Server liest, sieht Namen, Antworten, Chat, Set-Namen (`MemeState.sets`), Vorlagen-IDs und Zugangsdaten der Spieler |
| Vorlagen-ID | SHA-256 des Bildes | Ein bekanntes Bild ist sofort zu erkennen |
| Vorladen von Medien | ChaCha20 ohne eigene Echtheitsprüfung, Schlüssel in den Schnappschüssen | Der Server kann mitlesen |
| Feste Sets (`/memes/…`) | Unverschlüsselt, nur durch die Anmeldung davor geschützt | Eine Kopie der Festplatte genügt |

Auf dem eigenen Server liegen zurzeit **keine** Meme-Sets. Dort gibt es also nichts umzustellen und keine alten Backups
mit Sets aus Quizmos Datenverzeichnis.

## 3. Bedrohungsmodell

### Was geschützt wird
Bilder und andere Medien, Set-Namen, Vorlagennamen, Textfelder, der Bibliotheksschlüssel und in versiegelten Räumen
auch der übrige Spielverkehr.

### Gegen wen

| Angreifer | Kann | Bekommt |
| --- | --- | --- |
| Dieb einer vollständigen Serverkopie (Platte, Umgebung, Logs, Arbeitsspeicher, Backup) | alles lesen, was dort liegt | Nur verschlüsselte Blöcke, ihre Zahl, ungefähre Größe und Zeiten |
| Mitschneider der Leitung, der später einen Quantencomputer hat | heute aufzeichnen, später entschlüsseln | Nichts: Auch hinter TLS schützen 256-Bit-Schlüssel, die nie lesbar über die Leitung gingen, solange er den Raum-Code nicht hat |
| Fremder ohne Einladung | Adressen raten, Anfragen stellen | Immer dieselbe Antwort „404“ |
| Neugieriger Mitspieler | alles, was sein eigenes Gerät weiß | Nur Bilder, die sein Gerät zu diesem Zeitpunkt haben darf |
| Server, der Daten verändert | Blöcke tauschen, kürzen, alte einspielen, Nachrichten fälschen | Das Gerät erkennt es und zeigt nichts an |

### Wogegen es nicht hilft
* **Aktiv übernommener Server und Gäste im Browser.** Der Server liefert die Web-App aus. Eine manipulierte Web-App
  kann die Schlüssel des laufenden Spiels abgreifen. Öffnet sie ein Browser, der für die festen Sets freigeschaltet ist,
  kann sie auch diese lesen (Entscheidung in Abschnitt 10). Installierte Apps betrifft das nicht.
* **Wer die Einladung hat, ist eingeladen.** Der Raum-Code enthält den Raumschlüssel. Auch ein Messenger,
  über den das Bild verschickt wird, kann ihn lesen. Wer den Code später findet und den Verkehr mitgeschnitten hat, bräuchte zusätzlich einen Quantencomputer, um das Spiel nachträglich zu lesen.
* **Ein Mitspieler, der mit dem Server zusammenarbeitet**, kann sich gegenüber anderen Gästen als Host ausgeben, denn
  alle Gäste eines Raums kennen denselben Raumschlüssel.
* **Kopien auf Geräten.** Ein gezeigtes Bild lässt sich abfotografieren oder behalten.
* **Metadaten.** Der Server sieht Zeiten, Anzahl, ungefähre Größen, IP-Adressen und die Anmeldung am Proxy.
* **Selbstlernmodus und gemeinsames Bearbeiten** bleiben unverändert und sind nicht Teil dieses Tickets.

## 4. Schlüssel

Alle Schlüssel sind 256 Bit lang und kommen aus dem Zufallsgenerator des Betriebssystems. Abgeleitet wird mit
HKDF-SHA256. Keiner davon hängt allein an RSA
oder elliptischen Kurven.

| Schlüssel | Wer hat ihn | Zweck |
| --- | --- | --- |
| Raumschlüssel `R` | Host und Gäste, aus dem Raum-Code | Versiegelt die Nachrichten |
| Medienschlüssel des Spiels `M` | nur der Host, im Arbeitsspeicher | Daraus folgt je Datei ein Dateischlüssel |
| Bibliotheksschlüssel `L` | der Betreiber als Datei; freigeschaltete Apps im sicheren Speicher, Browser so, dass ihn niemand auslesen kann | Katalog und Dateischlüssel der festen Sets |
| Dateischlüssel | das Gerät, das die Datei jetzt haben darf | `HKDF(M oder L, info = "quizmo/file/1" + Block-ID)` |

* Gäste bekommen **nie** `M` oder `L`, nur einzelne Dateischlüssel. Daraus lässt sich nicht zurückrechnen. Deshalb wird
  der Dateischlüssel nicht aus `R` abgeleitet: Sonst könnte jeder Gast mit der Block-ID jedes Bild vorab öffnen.
* `R` und `M` gelten für einen Raum. Sie stehen in keiner Datei und in keinem Log. Startet die Host-App neu, entsteht ein
  neuer Raum mit neuem Link und neuem Code. Nach einer bloßen Verbindungsstörung bleibt alles gültig.

## 5. Wie der Raumschlüssel auf die Geräte kommt

### Befund
Gemessen mit Chromium: Eine Seite mit `#k=…` antwortet mit einer Weiterleitung auf eine andere Adresse, danach steht
`#k=…` in der Adresse **der anderen Seite**. Hinter der Google-Anmeldung landet der Schlüssel damit auf
`accounts.google.com`, wo Skripte ihn lesen können, und nach der Rückkehr fehlt er.

### Lösung: Einladung und Raum-Code getrennt
1. Der Einladungslink bleibt, wie er ist, und enthält keinen Schlüssel.
2. Der Host zeigt daneben den **Raum-Code**, einen QR-Code mit Server, Raum und Raumschlüssel. Ein Code gilt für alle
   Gäste. Er lässt sich als Bild kopieren, speichern und teilen.
3. Nach dem Öffnen des Links und der Anmeldung fragt Quizmo einmal nach dem Raum-Code. Danach merkt sich das Gerät den
   Schlüssel für diesen Raum (höchstens 12 Stunden, gelöscht beim Verlassen).

| Gerät | So kommt der Code hinein |
| --- | --- |
| PC, App und Browser | Screenshot mit Strg+V oder „Einfügen“, Bilddatei auswählen oder hineinziehen |
| Handy, App und Browser | „Bild auswählen“ aus der Galerie, dort auch direkt ein Foto aufnehmen |
| Ohne Bild, etwa mit Screenreader | Derselbe Code als Text, kopieren und einfügen |

* Das Bild wird **nur auf dem Gerät** gelesen und nie hochgeladen oder gespeichert.
* Der Code ist absichtlich kein Link. Sonst öffnete die Handykamera ihn im Browser, und der Schlüssel stünde wieder in
  einer Adresse. Neben dem Code steht deshalb, dass er in Quizmo gelesen wird. Manche Kamera-Apps bieten für solchen
  Text eine Websuche an, die sollte niemand antippen.
* In den Apps genügt der Raum-Code allein, denn er nennt auch den Server und, falls der Server einen verlangt, dessen
  Zugangsschlüssel (`QUIZMO_ACCESS_KEY`, steht ohnehin im Einladungslink).
* Handys lesen den Code mit der Kamera in Quizmo, in der App und im Browser. Auf dem TV steht er nur, wenn die
  Spielleitung das für diesen Raum einschaltet.
* Die Kamera im Browser braucht `Permissions-Policy: camera=(self)` vom Server und von jedem Proxy davor. Ein Foto über
  „Bild auswählen“ geht auch ohne.

### TV
Ein TV kann nichts einfügen und nichts fotografieren. Deshalb geht es dort andersherum:
1. Der TV erzeugt einen Einmalschlüssel und zeigt ihn als **TV-Code** mit einer Prüfnummer.
2. Jemand im Raum liest den Code in Quizmo ein (Foto oder Screenshot), vergleicht die Nummer und tippt auf „TV verbinden“.
3. Sein Gerät schickt dem TV den Raumschlüssel, versiegelt mit dem Einmalschlüssel. Das Relay sieht nur Chiffretext.

Wer einen fremden TV-Code einliest und bestätigt, lädt damit ein fremdes Gerät ein. Deshalb fragt Quizmo immer nach und
nennt Raum und Prüfnummer. Einen kurzen Code zum Abtippen gibt es nicht, das Relay könnte ihn durchprobieren.

## 6. Versiegelter Nachrichtenweg

* Jede Verbindung zwischen Gast und Host beginnt mit dem veröffentlichten Muster `NNpsk0` aus dem
  [Noise-Protokoll](https://noiseprotocol.org/noise.html) (X25519, AES-256-GCM, SHA-256), mit `R` als vorab geteiltem
  Schlüssel. Danach hat jede Richtung einen eigenen Schlüssel und einen Zähler. Wiederholte, vertauschte oder fehlende
  Nachrichten beenden die Verbindung.
* **Warum beides:** `R` hält auch dann, wenn X25519 einmal durch Quantencomputer fällt. X25519 schützt alte Mitschnitte,
  falls der Raum-Code später in falsche Hände gerät, und verhindert, dass Gäste mit `R` einander mitlesen.
* Der gemeinsame Teil eines Schnappschusses (#152) wird nur einmal versiegelt, mit einem zufälligen Gruppenschlüssel, den
  jeder Gast über seine eigene Verbindung bekommt. Der persönliche Teil nennt Zähler und Prüfwert des gemeinsamen,
  damit der Server keinen anderen unterschieben kann. Dieser Teil ist **unsere eigene Zusammensetzung** aus
  Standardbausteinen und deshalb ein Schwerpunkt der Sicherheitsprüfung.
* **Kein Rückfall:** Ein Gerät mit Raumschlüssel nimmt nichts Unversiegeltes an, außer „Raum voll“ und „Raum
  geschlossen“. Ältere Apps bekommen den Hinweis, Quizmo zu aktualisieren.
* Vor dem Versiegeln wird nicht komprimiert, weil die Länge sonst Inhalte verraten kann.
* Mit-Hosts brauchen den Raum-Code genauso wie Spieler. TV- und Mit-Host-Links tragen keinen Schlüssel.

## 7. Speicherformat der Blöcke

Kein eigenes Verfahren, sondern [AES-GCM-HKDF-Streaming aus Google Tink](https://developers.google.com/tink/streaming-aead/aes_gcm_hkdf_streaming)
mit 256-Bit-Schlüssel, SHA-256 und 64 KiB je Stück (Sicherheitsanalyse: Hoang und Shen, 2020).

* Kopf: Länge (1 Byte), Salz (32), Nonce-Anfang (7). Nonce je Stück: Anfang, Nummer (4), Kennzeichen für das letzte
  Stück (1). So fällt jedes veränderte, vertauschte oder fehlende Stück auf, und jedes Stück ist einzeln prüfbar.
* Die Block-ID geht als Zusatzdaten ein. Ein Block unter fremder ID lässt sich nicht öffnen.
* Block-IDs sind 256 zufällige Bits und haben nichts mit dem SHA-256 der Datei zu tun.
* **Größe verschleiern:** Die genaue Dateigröße würde bekannte Bilder verraten. Der Inhalt beginnt deshalb mit der echten
  Länge (8 Bytes) und wird nach dem Padmé-Verfahren aufgefüllt, höchstens etwa 12 % mehr.
* Nach dem Entschlüsseln prüft das Gerät den SHA-256 gegen die Vorlagen-ID. Erst dann wird etwas angezeigt.
* Das Format kennt keine Memes. Medientyp und Verwendung stehen nur in der versiegelten Freigabe
  (`Block-ID, Dateischlüssel, SHA-256, MIME-Typ`).

## 8. Hochladen, Ausliefern, Löschen

### Bilder eines Spiels
1. Der Host verschlüsselt nur, was das Spiel braucht: die nächsten Vorlagen, Kandidaten fürs Neu-Ziehen und das Meme auf
   der Bühne, jedes Bild einmal.
2. Er lädt über eine eigene Verbindung in Stücken hoch, damit das Spiel nicht wartet (der Proxy lässt je
   HTTP-Anfrage nur 64 KB zu). Das Recht dazu gibt das Relay nur dem Host des Raums. Der Fortschritt ist sichtbar.
3. Ist ein Block vollständig, gibt der Host ihn frei: mit dem versiegelten Schnappschuss, nur an die Geräte, für die
   `MemeState.mayStream` oder `mayShowOnTv` es erlaubt. **Vorher kennt das Gerät weder Kennung noch Schlüssel.** Der
   Server muss die Spielregeln dafür nicht kennen.
4. Das Gerät lädt den Block, prüft, entschlüsselt und nutzt den Zwischenspeicher aus #211.

### Löschen
* Blöcke liegen je Raum in einem eigenen Ordner. Er wird gelöscht, wenn der Raum endet, wenn der Host länger als
  5 Minuten fehlt und spätestens nach 12 Stunden.
* Beim Start leert der Server alle Raum-Ordner. Kommt der Host danach in seinen Raum zurück, lädt er Fehlendes neu hoch.
* Selbst eine übersehene Datei wäre wertlos, denn `M` existiert nur im Arbeitsspeicher des Hosts.

### Grenzen (Startwerte, werden gemessen)

| Grenze | Wert |
| --- | --- |
| Ein Block | 64 MiB |
| Je Raum | 512 MiB und 4.000 Blöcke |
| Ganzer Server | 4 GiB, einstellbar, 0 schaltet ab |
| Gleichzeitige Downloads je Raum | 32, weitere warten |

Ist eine Grenze erreicht, sagt Quizmo das dem Host. Geräte ohne die Sets sehen dann wie heute die Import-Karte.

### Schalter
Wie bei #211 unter „Experimentell“, zunächst aus. Er gilt für neue Räume. Ausgeschaltet bleibt alles wie in 1.10.1.

## 9. Feste Meme-Sets

* `tool/import_meme_store.dart` verschlüsselt auf dem Rechner des Betreibers und schreibt nur Blöcke. Set-Namen,
  Vorlagennamen und Textfelder stehen in verschlüsselten Blöcken.
* Die Adresse des Katalogs folgt aus `L`. Wer den Schlüssel nicht hat, findet ihn nicht. Der Katalog trägt eine
  fortlaufende Nummer, damit die App merkt, wenn der Server einen alten ausliefert.
* Beim ersten Import erzeugt das Werkzeug eine Schlüsseldatei. Der Betreiber liest sie auf seinem eigenen Gerät ein und gibt
  sie nicht weiter.
* **Freischalten je Gerät:** Das neue Gerät zeigt einen Code mit einem frisch erzeugten öffentlichen Schlüssel und einem
  Einmalgeheimnis. Der Betreiber liest ihn als Bild ein und tippt die 15-stellige Nummer ab, die das neue Gerät getrennt vom
  Bild zeigt und die er sich vorlesen lässt. Sein eigenes Gerät zeigt sie nicht. Erst wenn sie passt, geht `L` versiegelt über
  den Server (`/relay/unlock/<Kennung>`), der nichts speichert. Verfahren: HPKE (RFC 9180) mit X25519, HKDF-SHA256 und
  AES-256-GCM in der Betriebsart mit vorab geteiltem Schlüssel, geprüft mit dem Testvektor des Standards.
  * Wer den Code sieht oder weiterleitet, kann nichts damit öffnen: Der private Schlüssel verlässt das Gerät nie.
  * Wer den Code austauscht, fällt durch die Nummer auf. Weil jemand schon lange vorher nach einem passenden eigenen Code
    suchen kann, schützen nicht die 10 Minuten, sondern die 15 Stellen und PBKDF2 mit 200.000 Runden je Versuch.
  * Wer den Code gesehen hat, kann dem Gerät einen eigenen Schlüssel schicken. Das Gerät nimmt nur einen an, zu dem es auf
    seinem Server Sets findet, und wartet sonst weiter. Wer sich unter derselben Adresse anmeldet, kann das Freischalten
    stören, aber nichts öffnen: Dann hilft ein neuer Code.
  * Wer nur mitschneidet, was der Server befördert, braucht auch mit einem Quantencomputer das Einmalgeheimnis aus dem Code.
    Nur wer beides hat, Code und Mitschnitt, könnte es dann öffnen.
  * Ein so freigeschaltetes Gerät bietet kein Weitergeben an. Wer sein eigenes Gerät zerlegt, kommt in der App trotzdem an
    den Schlüssel. Aussperren geht nur mit einem neuen Schlüssel.
* **Browser** halten `L` als Web-Crypto-Schlüssel. Weder Quizmo noch die Entwicklertools geben ihn heraus. Beim
  Freischalten liegt er kurz im Speicher der Seite, und wer den Browser oder seinen Profilordner zerlegt, kommt wie in der
  App an ihn.
* Schlüssel wechseln heißt neu importieren: neuer Schlüssel, neue Kennungen, danach werden die alten Blöcke gelöscht. Geht
  der Schlüssel verloren, hilft nur das Original.
* Die Adressen `/memes/…` entfallen.

**Folgen für die Website:** Ein Browser ohne Schlüssel bietet keine festen Sets an und sagt beim Hosten, wie man ihn
freischalten lässt. Eigene Sets im Browser gehen immer.

## 10. Entscheidungen

| Frage | Vorschlag | Begründung |
| --- | --- | --- |
| Nur Bilder oder den ganzen Nachrichtenweg versiegeln? | Den ganzen | Sonst sind die Kriterien zu Set-Namen, Arbeitsspeicher und Schlüsseln nicht erfüllbar |
| Wie kommt der Raumschlüssel zu den Gästen? | Als QR-Code, in Quizmo eingelesen | Entschieden (29.12.2026): keine Änderung am Proxy, kein Schlüssel in einer Adresse |
| Zwischenspeichern oder durchreichen? | Zwischenspeichern | Schon entschieden (28.12.2026) |
| Bibliotheksschlüssel verteilen | Jedes Gerät einzeln freischalten, die Datei bleibt beim Betreiber | Entschieden (30.12.2026): Eine Datei lässt sich weitergeben, eine Freischaltung nicht |
| Bibliotheksschlüssel im Browser? | Ja, nicht auslesbar | Entschieden (30.12.2026), **anders als im Ticket**: Es muss auch ganz ohne App gehen. Preis: Ein unbemerkt übernommener Server kann die Sets über einen freigeschalteten Browser lesen. Wer freischaltet, wird darauf hingewiesen |
| TV | Zeigt selbst einen Code, den jemand im Raum einliest | Kein schwacher Code nötig |

## 11. Messungen und Risiken

* **TLS:** Der eigene Server (Caddy 2.10.2) wählt X25519MLKEM768, wenn der Client es anbietet. Dart 3.14.3, die Basis der
  Apps, bietet es an (geprüft gegen einen fremden Server unter Windows). Offen: TLS 1.2 ist noch erlaubt, Safari und Android
  sind nicht gemessen. Nachgemessen am 30.12.2026: Chrome 159 bekommt TLS 1.3 mit X25519MLKEM768, OpenSSL 3.2 ohne dieses
  Verfahren TLS 1.3 mit X25519, TLS 1.1 wird abgelehnt. Steht in `deploy/README.md`.
* **Rechenzeit:** AES-256-GCM in reinem Dart schafft auf dem Entwicklungs-PC rund 15 MB/s und braucht 0,14 ms für 2 KB. Bei
  128 Gästen und 25 Schnappschüssen je Sekunde wäre das rechnerisch knapp ein halber Prozessorkern. Für Android als Host
  ist das vermutlich zu langsam für große Räume. Deshalb kommen die Verfahren des Betriebssystems zum Einsatz, wo es
  sie gibt, im Browser Web Crypto. Gemessen wird vor dem Einbau in das Spiel.
* **Im Browser** (Chromium, Entwicklungs-PC) nutzt derselbe Code Web Crypto: 4 MB verschlüsseln oder öffnen dauert rund
  50 ms, als JavaScript und als WebAssembly.
* **Speicher des Servers:** 512 MB für den Container. Blöcke werden nur durchgereicht, nie ganz im Speicher gehalten.
* **Leitung des Hosts:** In #211 kamen je Spieler und Runde 2 bis 3 MB zusammen. Gleiche Bilder gehen nur einmal hoch.

* **Lasttest des versiegelten Wegs** (`tool/bench/load_test.dart --relay` und `--sealed`, Entwicklungs-PC, 10, 50 und 100
  Spieler, Host und Relay in einem Prozess): Eine Frage kommt im Median nach 9 bis 52 ms an statt nach 8 bis 46 ms, bei
  100 Spielern spätestens nach 59 ms statt 62 ms. Der Beitritt dauert rund 20 ms länger. Kein Spieler und kein Schnappschuss
  ging verloren, die Buzzer-Reihenfolge stimmt. Der gemeinsame Teil eines Schnappschusses geht weiter nur einmal zum Relay.
  In einem von zwölf Läufen dauerten einzelne Beitritte bis 1,6 s; in sechs Wiederholungen kam das nicht wieder.
* **Android als Host eines Internet-Raums** ist nicht gemessen (kein Gerät angeschlossen).

## 12. Schritte der Umsetzung

Jeder Schritt ist für sich getestet und ohne Schalter unsichtbar.

1. **Kryptokern (erledigt, `lib/core/crypto/`):** Blockformat, Schlüsselableitung, Auffüllen, Aufbau der Codes. Geprüft mit
   Testvektoren aus der GCM-Spezifikation und RFC 5869 und in beide Richtungen mit Googles Tink.
2. **Versiegelter Nachrichtenweg (erledigt, noch ohne Bedienung):** Noise-Handshake (`noise_psk.dart`, geprüft mit den
   veröffentlichten Testvektoren), Kanal (`sealed_channel.dart`), Anschluss an `RelayHost` und `QuizClient`. Offen für die
   nächsten Schritte:
   * Der HTTP-Weg für Medien (`/api/media`: Bilder und Töne von Fragen, Profilbilder) lief noch lesbar durch das Relay. Seit
     Schritt 5 ist auch er versiegelt.
   * Dass ein Raum versiegelt ist, erfährt ein Gerät ohne Code vom Server (`/status`). Ein böswilliger Server könnte das
     verschweigen und den Namen eines solchen Gastes sehen, aber nie das Spiel. Seit Schritt 3 sagt es die Einladung selbst.
3. **Raum-Code und TV-Code (erledigt):** `presentation/room_code/` (anzeigen, einfügen, Bild auswählen, Text), der TV zeigt
   seinen Code selbst (`tv_code_panel.dart`) und bekommt den Schlüssel über `/rooms/<Raum>/screen/<Kennung>`
   (`screen_handover.dart`, `screen_rendezvous.dart`). Die Einladung trägt `sealed=1`, ein Kennzeichen ohne Geheimnis: Ein
   Gerät ohne Code fragt danach, bevor der Server einen Namen hört. Hineinziehen geht nur im Browser, in der Windows-App
   gibt es dafür Strg+V und „Bild auswählen“. Der Schalter für die Spielleitung bleibt bis Schritt 5 unsichtbar.
4. **Blockspeicher (erledigt):** `backend/room_blocks.dart` (Grenzen, Löschen), `backend/block_files.dart` (Ausliefern in
   Stücken), `core/net/block_uploader.dart` (Host). Hochgeladen wird über den WebSocket `/relay/blocks`, das Recht dazu ist
   das Geheimnis des Raums. Dateien sind nur nummeriert, welcher Block wo liegt, weiß nur der Arbeitsspeicher. Der Platz
   für alle Räume heißt `QUIZMO_ROOM_MEDIA_MB` (leer = 4096, 0 = aus) und braucht `QUIZMO_DATA_DIR`.
5. **Memes anschließen (erledigt):** `backend/meme_blocks.dart` lädt hoch, was die Party als Nächstes zeigt, jedes Bild
   einmal. Die Schlüssel gehen als `MediaGrantsMessage` über die versiegelte Verbindung, nach dem Schnappschuss und nur für
   Bilder aus der eigenen Ansicht (`memesInView`, ein Test vergleicht das mit `mayStream` und `mayShowOnTv`). Haben alle
   Geräte die Sets, wird nichts hochgeladen. Ist der Platz voll, verschwinden zuerst Bilder, die niemand mehr braucht; hilft
   das nicht, sagt es der Host, und Geräte ohne Sets sehen wieder die Import-Karte. `/api/media` ist in solchen Räumen
   versiegelt (`core/net/sealed_media.dart`): Die Adresse nennt eine Zufallszahl, Anfrage und Antwort liest nur der Host und
   das Gerät. Der Schalter „Internet-Räume verschlüsseln“ steht unter „Experimentell“. Nicht auf echten Geräten geprüft.
6. **Feste Sets (erledigt):** `tool/import_meme_store.dart` schreibt einen flachen Ordner verschlüsselter Blöcke
   (`core/crypto/library_key.dart`: alle Kennungen folgen aus `L`) und beim ersten Mal die Schlüsseldatei mit QR-Bild. Es
   weigert sich, den Schlüssel in den Ordner für den Server zu legen. `backend/fixed_blocks.dart` liefert einzelne Blöcke
   unter `/blocks/<Kennung>` und unter der Adresse eines Raums; `/memes/…` antwortet 404. Installierte Apps lesen die Sets mit
   `core/net/sealed_meme_store.dart`, der Schlüssel kommt über Einstellungen → „Feste Meme-Sets vom Server“ in den
   sicheren Speicher (`presentation/memes/server_library/`, im Browser eine leere Variante). In einem versiegelten Raum auf
   demselben Server gibt der Host nur die Schlüssel einzelner Bilder frei, hochgeladen wird nichts. Liegen die Sets auf einem
   anderen Server, gehen die Bilder durch den Raum. Im LAN lädt der Host sie und liefert sie wie bei #211 aus. In einem
   unverschlüsselten Internet-Raum brauchen Geräte die Sets selbst, das Host-Panel sagt es.
7. **Freischalten je Gerät (erledigt):** `core/net/device_unlock.dart`, `core/crypto/device_code.dart`, `hpke_psk.dart`, die
   Dialoge und der Schlüsselspeicher in `presentation/memes/server_library/`, auch im Browser. Die leere Variante für die
   Web-App aus Schritt 6 ist entfallen. Nicht auf echten Geräten geprüft.
8. **Abschluss:** Messungen auf echten Geräten, eigene Sicherheitsprüfung.

## 13. Nachweis der Akzeptanzkriterien

| Kriterium | Nachweis |
| --- | --- |
| Gerät ohne Sets spielt mit, auch iPhone, TV zeigt alles | Test mit echtem Relay, danach echte Geräte |
| Kein Klartext und kein Schlüssel in Daten, Logs, Anfragen | Test zeichnet alles auf, was der Server empfängt und schreibt, und sucht nach Bildern, IDs, Namen und Schlüsseln in allen üblichen Kodierungen |
| Serverkopie nutzlos | Derselbe Test, dazu ein Speicherabzug des Serverprozesses |
| App hostet mit festen Sets, Gäste im Browser | Test und Praxistest |
| Bibliotheksschlüssel nicht im Browser | **Bewusst aufgegeben** (Abschnitt 10). Stattdessen: nicht auslesbar (`test/web/library_key_vault_test.dart`), und nur bekannte Dateien fassen den Schlüssel an (`library_key_users_test.dart`) |
| Feste Sets nur verschlüsselt | Test des Werkzeugs, `/memes/…` antwortet 404 |
| Zweiter Medientyp ohne neues Format | Test mit einer Tondatei durch denselben Speicher |
| Veränderte, vertauschte, gekürzte Blöcke | Test je Fall und Stück |
| Fremde bekommen keinen Hinweis | Gleiche Antwort für unbekannte, gelöschte und fremde Kennungen |
| Kein Bild zu früh | Test: Freigaben stimmen mit `mayStream` und `mayShowOnTv` überein |
| Nichts bleibt übrig | Test für Ende, Ablauf, Absturz und Neustart |
| TLS gemessen | Abschnitt 11 und `deploy/README.md` |
| Sicherheitsprüfung | Schritt 8 |
