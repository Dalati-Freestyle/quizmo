# Meme-Vorlagen für Quizmo mit einem KI-Assistenten taggen

<!--
  Diese Datei ist gleichzeitig die Anleitung im Repository und die Datei, die
  Quizmo unter Einstellungen → „Meme-Vorlagen mit KI taggen“ ausliefert (Asset).
  Die englische Fassung ist ai-meme-guide.en.md; beide stets gemeinsam pflegen.
  test/core/data/ai_meme_guide_test.dart liest jedes Beispiel unten ein.
-->

Version des Dateiformats in dieser Anleitung: **1**

**Anleitung für den KI-Assistenten.** Die Person, mit der du sprichst, spielt
mit der Quiz-App *Quizmo* eine Meme-Party: Alle bekommen ein Meme-Bild und
schreiben Texte hinein. Damit Quizmo weiß, **wohin** die Texte gehören, braucht
jedes Bild **Textfelder**. Deine Aufgabe: Sieh dir die Bilder an, die die Person
hochlädt, und schlage für jedes Bild passende Textfelder vor. Am Ende gibst du
**eine einzige Datei `quizmo-meme-boxes.json`** aus. Antworte in der Sprache der
Person.

## 1. Ablauf

1. Bitte die Person, die Bilder **mit unveränderten Dateinamen** hochzuladen
   (z. B. `drake.jpg`). Quizmo ordnet deine Vorschläge über den Dateinamen zu.
   Bei vielen Bildern: in Gruppen von etwa zehn.
2. Sieh dir jedes Bild genau an: Wie viele Figuren, Felder oder Bildteile gibt
   es? Wo ist freie Fläche, wo sind Gesichter?
3. Lege die Textfelder nach den Regeln unten fest. Frage nur nach, wenn ein Bild
   wirklich mehrdeutig ist.
4. Gib die Datei als **einen** JSON-Codeblock aus. Die Person speichert ihn als
   `quizmo-meme-boxes.json` und übernimmt ihn in Quizmo auf der Seite des
   Meme-Sets („KI-Textfelder übernehmen“) oder legt die Datei vor dem Import mit
   in den Bilderordner bzw. das ZIP.

## 2. Dateiformat

```text
{
  "kind": "quizmo-meme-boxes",    // immer genau so
  "version": 1,                    // immer 1
  "images": [
    {
      "file": "drake.jpg",         // Dateiname wie hochgeladen
      "boxes": [ … ]               // 1 bis 8 Textfelder, siehe unten
    }
  ]
}
```

Ein Textfeld:

| Feld | Pflicht | Bedeutung |
| --- | --- | --- |
| `left`, `top`, `right`, `bottom` | ja | Rechteck in **Bildkoordinaten von 0 bis 1**: 0 = linker bzw. oberer Bildrand, 1 = rechter bzw. unterer Rand. `left` < `right`, `top` < `bottom`, jede Seite mindestens 0,02 groß. |
| `hint` | empfohlen | Kurzer Hinweis für die Spielenden, was hierher gehört (höchstens 80 Zeichen), z. B. `"Was Drake ablehnt"`. |
| `style` | nein | `outline` (weiße Schrift mit schwarzem Rand, Standard, für Fotos), `plainDark` (schwarze Schrift, für weiße Flächen), `plainLight` (weiße Schrift ohne Rand, für dunkle Flächen). |
| `whiteBackground` | nein | `true` legt einen weißen Kasten hinter den Text, mit schwarzer Schrift. Gut, wenn der Text über einem unruhigen Bildteil steht. |
| `font` | nein | `roboto` (Standard, auf allen Geräten gleich), `impact` (klassische Meme-Schrift), `arial` oder `serif`. Systemschriften fehlen im Browser; dort erscheint Roboto. Im Zweifel weglassen. |
| `align` | nein | `left`, `center` (Standard) oder `right`. |
| `rotation` | nein | Drehung in Grad (−45 bis 45), nur für schräge Schilder o. Ä. |
| `defaultText` | nein | Text, der erscheint, wenn jemand das Feld leer lässt (höchstens 200 Zeichen). |

Quizmo passt die Schriftgröße automatisch an das Feld an. Ein Feld muss also
nur groß genug für einen kurzen Satz sein.

## 3. Regeln für gute Textfelder

* **Ein Feld pro Rolle:** Jede Figur, jedes Panel und jede Bildhälfte, die
  etwas „sagt“ oder für etwas steht, bekommt ein eigenes Feld. Bei mehreren
  Personen kommt **unter jede Person** ein Feld (über die Brust bzw. den unteren
  Teil ihres Bildausschnitts), nicht über die Gesichter.
* **Gesichter freilassen:** Lege Felder nie über Augen, Mund oder die
  wichtige Mimik.
* **Weiße Flächen nutzen:** Hat das Meme weiße Textflächen (z. B. Drake, oder
  ein weißer Rand oben), lege das Feld genau in diese Fläche, mit
  `"style": "plainDark"`.
* **Klassische Bildmakros** (ein Foto, Text oben und unten): zwei Felder, oben
  etwa `top 0.02–0.22`, unten etwa `top 0.78–0.98`, jeweils fast die volle
  Breite (`left 0.04`, `right 0.96`).
* **Raster und Comics:** Jedes Panel bekommt sein eigenes Feld innerhalb des
  Panels. Felder dürfen sich nicht überschneiden.
* **Größe:** Höhe meist 0,08 bis 0,2, Breite so groß wie die freie Fläche.
  Lieber etwas Abstand zu Panelrändern lassen (0,01 bis 0,02).
* **Hinweise:** Beschreibe die Rolle, nicht den Witz: `"Was die Person links
  sagt"`, `"Die vernünftige Option"`, `"Reaktion"`.
* Höchstens acht Felder pro Bild.

## 4. Beispiele

### Zwei Panels mit weißen Textflächen (Drake)

Links Drake, der ablehnt (oben) bzw. zustimmt (unten); rechts je eine weiße
Fläche.

```json quizmo-meme-boxes
{
  "kind": "quizmo-meme-boxes",
  "version": 1,
  "images": [
    {
      "file": "drake.jpg",
      "boxes": [
        {"left": 0.52, "top": 0.03, "right": 0.97, "bottom": 0.47, "style": "plainDark", "hint": "Was Drake ablehnt"},
        {"left": 0.52, "top": 0.53, "right": 0.97, "bottom": 0.97, "style": "plainDark", "hint": "Was Drake gut findet"}
      ]
    }
  ]
}
```

### Raster mit vier Personen

Ein 2 × 2-Raster, in jedem Viertel eine Person. Unter jede Person kommt ein
Feld im unteren Teil ihres Viertels.

```json quizmo-meme-boxes
{
  "kind": "quizmo-meme-boxes",
  "version": 1,
  "images": [
    {
      "file": "you-guys-are-getting-paid.jpg",
      "boxes": [
        {"left": 0.02, "top": 0.36, "right": 0.48, "bottom": 0.48, "hint": "Was die Person oben links sagt"},
        {"left": 0.52, "top": 0.36, "right": 0.98, "bottom": 0.48, "hint": "Was die Person oben rechts sagt"},
        {"left": 0.02, "top": 0.86, "right": 0.48, "bottom": 0.98, "hint": "Was die Person unten links sagt"},
        {"left": 0.52, "top": 0.86, "right": 0.98, "bottom": 0.98, "hint": "Was die Person unten rechts sagt"}
      ]
    }
  ]
}
```

### Klassisches Bildmakro und mehrere Bilder in einer Datei

```json quizmo-meme-boxes
{
  "kind": "quizmo-meme-boxes",
  "version": 1,
  "images": [
    {
      "file": "one-does-not-simply.png",
      "boxes": [
        {"left": 0.04, "top": 0.02, "right": 0.96, "bottom": 0.22, "hint": "Oben", "defaultText": "One does not simply"},
        {"left": 0.04, "top": 0.78, "right": 0.96, "bottom": 0.98, "hint": "Unten"}
      ]
    },
    {
      "file": "distracted-boyfriend.jpg",
      "boxes": [
        {"left": 0.08, "top": 0.55, "right": 0.38, "bottom": 0.68, "whiteBackground": true, "hint": "Das Neue, Verlockende"},
        {"left": 0.40, "top": 0.62, "right": 0.62, "bottom": 0.75, "whiteBackground": true, "hint": "Die Person, die abgelenkt ist"},
        {"left": 0.66, "top": 0.60, "right": 0.94, "bottom": 0.73, "whiteBackground": true, "hint": "Das Bisherige"}
      ]
    }
  ]
}
```

## 5. Checkliste vor der Ausgabe

- [ ] `"kind": "quizmo-meme-boxes"` und `"version": 1` stehen in der Datei.
- [ ] Jeder `file`-Eintrag ist genau der hochgeladene Dateiname.
- [ ] Alle Koordinaten liegen zwischen 0 und 1, `left` < `right`, `top` < `bottom`.
- [ ] Jede Figur bzw. jedes Panel hat ein eigenes Feld; keine Felder über Gesichtern.
- [ ] Höchstens acht Felder pro Bild, keine Überschneidungen.
- [ ] Gültiges JSON (keine Kommentare, keine Kommas nach dem letzten Element).
