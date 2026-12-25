# Draw

A Deepscape plugin app for freehand drawing on an infinite canvas. Strokes are vectors, pictures — SVG artwork and screenshots — can be pasted in to annotate, and a drawing is saved as an SVG file.

## Build

```
cd app/draw && go build -o dist/ds-draw .
```

The page (`web/`) is embedded into the binary, so rebuild after changing it. `dist/` is symlinked from `~/.deepscape/apps/draw`.

## Controls

| Input | Action |
|---|---|
| Drag | Draw; select or move with the select tool; or erase with the eraser: strokes it crosses fade, and go when the button is released |
| Space | Switch between the pen and the eraser; from the select tool, back to the pen |
| V | Select tool: click a stroke or picture, or drag a box around several, ⇧ to add or take out; drag the selection to move it. The box takes the strokes it touches and the pictures all inside it; ⇧-drag draws one from on top of a picture |
| ⌘A, ⌃A | Select everything, to move or delete, without leaving the current tool |
| Delete | Delete the selection |
| ⌘C / ⌘X | Copy / cut the selection, as SVG |
| ⌘V | Paste SVG text, SVG files or images at the pointer |
| 1 – 6 | Pick a color: ink, red, orange, green, blue, purple |
| Drag a square at a corner of the selection, with the select tool | Resize the selection in proportion |
| Drag from just outside such a corner | Turn the selection; ⇧ stops at every 15° |
| Right-click the selection, with the select tool | Menu: cut, copy, delete, rotate, go back to the size or angle things were drawn or pasted at, and reorder pictures |
| P | Switch between light and dark paper |
| G | Cycle the dot grid: none, small, large |
| Esc | Drop the stroke, erase or move in progress; otherwise clear the selection |
| Scroll, ⌥-drag, middle-button drag | Pan |
| Pinch, ⌘-scroll, + / - | Zoom |
| 0 | Show the whole drawing, at full size if it fits |
| ⌘Z / ⇧⌘Z | Undo / redo |
| ⌘S / ⇧⌘S | Save / save to another file, which becomes the tab's |
| ⌘O | Open an SVG in the tab |

The zoom keys work with ⌘ too.

The pen is equally wide on screen at any zoom, so a stroke drawn zoomed in is finer.

## Args

| Key    | Values | Description |
|--------|--------|-------------|
| `file` | path   | The SVG file to draw on, created with the first change if it doesn't exist. Without one the app gives the tab a draft, `~/.deepscape/draw/<id>.svg`. |

The dot grid isn't an arg: the last one picked is what the next tabs open with, kept in `~/.deepscape/draw/settings.json`.

## Pictures

- Pictures are under all strokes, and the eraser leaves them alone.
- Resizing and turning apply to the whole selection, so notes selected with a picture stay in place on it. Resetting a single picture takes them along too.
- A paste from a drawing brings back its strokes and pictures; any other SVG becomes one picture.
- An SVG that has anything Draw doesn't write, such as artwork from another program, opens as a picture. Its file is never written: the first change moves the tab to a draft, which ⌘S offers to save as `<name>.annotated.svg`.
- A picture's data is in the drawing's file, as a data URL. The page sends it to the app once and from then on only its id; the app puts the data into the text it saves (`images.go`, `drawings.go`).

## Files

- The file has one group, with an `<image>` per picture and then a `<path>` per stroke, an item to a line (`svg.js`).
- Turning or resizing an item leaves its points or box as they were drawn and is kept as its `transform`, so either can be reset.
- The paper follows the tab's theme until it's switched; the choice is part of the drawing and saved in its file.
- Saving, reloading and drafts work as in every app with documents: see [app/pluginkit/document](../pluginkit/document/README.md).

## How it works

- `<uuid>/?<args>` serves the page. `web/js/main.js` ties together the drawing and its undo history (`drawing.js`), its items (`item.js`, `stroke.js`, `picture.js`), the clipboard (`clipboard.js`), the view (`view.js`), what a drag does (`gestures.js`), the selection (`selection.js`, `frame.js`) and its menu (`menu.js`, `arrange.js`), the mouse pointer (`pointer.js`) and the canvas (`renderer.js`), which redraws the vectors at every zoom.
- The drawing is the tab's document, kept in its file by `pluginkit/document`. Its page scripts are served under `static/document/`.
- The view isn't kept: a drawing opens fitted to the page.
