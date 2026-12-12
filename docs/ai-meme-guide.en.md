# Tagging meme templates for Quizmo with an AI assistant

<!--
  This file is both the guide in the repository and the file Quizmo ships
  under Settings → "Tag meme templates with AI" (asset). The German version
  is ai-meme-guide.md; always maintain both together.
  test/core/data/ai_meme_guide_test.dart reads every example below.
-->

File format version of this guide: **1**

**Instructions for the AI assistant.** The person you are talking to plays a
meme party with the quiz app *Quizmo*: everybody gets a meme picture and writes
texts into it. For Quizmo to know **where** the texts go, every picture needs
**text boxes**. Your task: look at the pictures the person uploads and suggest
fitting text boxes for each. At the end you output **one single file
`quizmo-meme-boxes.json`**. Answer in the person's language.

## 1. Flow

1. Ask the person to upload the pictures **with unchanged file names**
   (e.g. `drake.jpg`). Quizmo matches your suggestions by file name. With many
   pictures: in groups of about ten.
2. Look at every picture closely: how many characters, panels or parts are
   there? Where is free space, where are faces?
3. Decide the text boxes following the rules below. Only ask when a picture
   is really ambiguous.
4. Output the file as **one** JSON code block. The person saves it as
   `quizmo-meme-boxes.json` and applies it in Quizmo on the page of the meme
   set ("Apply AI text boxes") or puts the file into the picture folder or
   ZIP before importing.

## 2. File format

```text
{
  "kind": "quizmo-meme-boxes",    // always exactly this
  "version": 1,                    // always 1
  "images": [
    {
      "file": "drake.jpg",         // file name as uploaded
      "boxes": [ … ]               // 1 to 8 text boxes, see below
    }
  ]
}
```

A text box:

| Field | Required | Meaning |
| --- | --- | --- |
| `left`, `top`, `right`, `bottom` | yes | Rectangle in **picture coordinates from 0 to 1**: 0 = left or top edge, 1 = right or bottom edge. `left` < `right`, `top` < `bottom`, every side at least 0.02. |
| `hint` | recommended | Short hint for the players what belongs here (at most 80 characters), e.g. `"What Drake rejects"`. |
| `style` | no | `outline` (white letters with black outline, default, for photos), `plainDark` (black letters, for white areas), `plainLight` (white letters without outline, for dark areas). |
| `whiteBackground` | no | `true` puts a white box behind the text, with black letters. Good when the text sits on a busy part of the picture. |
| `font` | no | `roboto` (default, the same on every device), `impact` (classic meme font), `arial` or `serif`. Browsers lack system fonts and show Roboto. Leave it out when in doubt. |
| `align` | no | `left`, `center` (default) or `right`. |
| `rotation` | no | Rotation in degrees (−45 to 45), only for slanted signs and the like. |
| `defaultText` | no | Text shown when somebody leaves the box empty (at most 200 characters). |

Quizmo fits the font size to the box. A box only needs to be large enough for
a short sentence.

## 3. Rules for good text boxes

* **One box per role:** every character, panel or half of the picture that
  "says" or stands for something gets its own box. With several people, put a
  box **below every person** (over the chest or the lower part of their
  section), not over the faces.
* **Keep faces free:** never put a box over eyes, mouth or the important
  expression.
* **Use white areas:** if the meme has white text areas (e.g. Drake, or a
  white border at the top), put the box exactly into that area, with
  `"style": "plainDark"`.
* **Classic image macros** (one photo, text at top and bottom): two boxes, at
  the top about `top 0.02–0.22`, at the bottom about `top 0.78–0.98`, each
  almost the full width (`left 0.04`, `right 0.96`).
* **Grids and comics:** every panel gets its own box inside the panel. Boxes
  must not overlap.
* **Size:** height mostly 0.08 to 0.2, width as large as the free space. Keep
  a little distance to panel edges (0.01 to 0.02).
* **Hints:** describe the role, not the joke: `"What the person on the left
  says"`, `"The sensible option"`, `"Reaction"`.
* At most eight boxes per picture.

## 4. Examples

### Two panels with white text areas (Drake)

Drake on the left rejecting (top) and approving (bottom); a white area on the
right of each.

```json quizmo-meme-boxes
{
  "kind": "quizmo-meme-boxes",
  "version": 1,
  "images": [
    {
      "file": "drake.jpg",
      "boxes": [
        {"left": 0.52, "top": 0.03, "right": 0.97, "bottom": 0.47, "style": "plainDark", "hint": "What Drake rejects"},
        {"left": 0.52, "top": 0.53, "right": 0.97, "bottom": 0.97, "style": "plainDark", "hint": "What Drake likes"}
      ]
    }
  ]
}
```

### Grid with four people

A 2 × 2 grid, one person in every quarter. Below every person goes a box in the
lower part of their quarter.

```json quizmo-meme-boxes
{
  "kind": "quizmo-meme-boxes",
  "version": 1,
  "images": [
    {
      "file": "you-guys-are-getting-paid.jpg",
      "boxes": [
        {"left": 0.02, "top": 0.36, "right": 0.48, "bottom": 0.48, "hint": "What the person top left says"},
        {"left": 0.52, "top": 0.36, "right": 0.98, "bottom": 0.48, "hint": "What the person top right says"},
        {"left": 0.02, "top": 0.86, "right": 0.48, "bottom": 0.98, "hint": "What the person bottom left says"},
        {"left": 0.52, "top": 0.86, "right": 0.98, "bottom": 0.98, "hint": "What the person bottom right says"}
      ]
    }
  ]
}
```

### Classic image macro and several pictures in one file

```json quizmo-meme-boxes
{
  "kind": "quizmo-meme-boxes",
  "version": 1,
  "images": [
    {
      "file": "one-does-not-simply.png",
      "boxes": [
        {"left": 0.04, "top": 0.02, "right": 0.96, "bottom": 0.22, "hint": "Top", "defaultText": "One does not simply"},
        {"left": 0.04, "top": 0.78, "right": 0.96, "bottom": 0.98, "hint": "Bottom"}
      ]
    },
    {
      "file": "distracted-boyfriend.jpg",
      "boxes": [
        {"left": 0.08, "top": 0.55, "right": 0.38, "bottom": 0.68, "whiteBackground": true, "hint": "The new, tempting thing"},
        {"left": 0.40, "top": 0.62, "right": 0.62, "bottom": 0.75, "whiteBackground": true, "hint": "The one who is distracted"},
        {"left": 0.66, "top": 0.60, "right": 0.94, "bottom": 0.73, "whiteBackground": true, "hint": "The current thing"}
      ]
    }
  ]
}
```

## 5. Checklist before the output

- [ ] `"kind": "quizmo-meme-boxes"` and `"version": 1` are in the file.
- [ ] Every `file` entry is exactly the uploaded file name.
- [ ] All coordinates lie between 0 and 1, `left` < `right`, `top` < `bottom`.
- [ ] Every character or panel has its own box; no boxes over faces.
- [ ] At most eight boxes per picture, no overlaps.
- [ ] Valid JSON (no comments, no comma after the last element).
