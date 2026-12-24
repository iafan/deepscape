# Draw

A Deepscape plugin app for freehand drawing on an infinite canvas. Strokes are vectors, and a drawing is saved as an SVG file.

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
| V | Select tool: click a stroke or drag a box around several, ⇧ to add or take out; drag the selection to move it |
| ⌘A, ⌃A | Select everything, to move or delete, without leaving the current tool |
| Delete | Delete the selection |
| 1 – 6 | Pick a color: ink, red, orange, green, blue, purple |
| G | Cycle the dot grid: none, small, large |
| Esc | Drop the stroke, erase or move in progress; otherwise clear the selection |
| Scroll, ⌥-drag, middle-button drag | Pan |
| Pinch, ⌘-scroll, + / - | Zoom |
| 0 | Show the whole drawing, at full size if it fits |
| ⌘Z / ⇧⌘Z | Undo / redo |
| ⌘S / ⇧⌘S | Save / save to another file, which becomes the tab's |
| ⌘O | Open an SVG, which becomes the tab's file |

The zoom keys work with ⌘ too.

The pen is equally wide on screen at any zoom, so a stroke drawn zoomed in is finer.

## Args

| Key     | Values | Description |
|---------|--------|-------------|
| `file`  | path | The SVG file to draw on, created with the first change if it doesn't exist. Without one the drawing is untitled. |
| `draft` | 16 hex digits | Names the tab's draft (see below). Set by the app. |

The dot grid isn't an arg: the last one picked is what the next tabs open with, kept in `~/.deepscape/draw/settings.json`.

## Drawing on a file

- Any SVG can be drawn on. The strokes go into a group of their own at the end of the file, one `<path>` to a line, and the rest of the file keeps its exact text (`svg.js`, `background.js`). The artwork itself can't be selected or erased, and the page turns light under it, as artwork is mostly made for white.
- Strokes past the artwork's edge enlarge the file's `viewBox`, `width` and `height`. The group keeps the original values, which come back when those strokes go.
- The file is saved 10 seconds after a change, with everything drawn by then, and at once on ⌘S and when the tab closes.
- When something else changes the file, the tab loads the new version as an edit, so undo brings the previous drawing back — and saves it to the file. With unsaved changes, it asks which version to keep. A version that isn't readable as SVG is never loaded, and overwritten only if the user agrees.

⌘S on an untitled drawing, ⇧⌘S and ⌘O pick a file through the File System Access API (`file-dialogs.js`), and Deepscape gives the app its path ([docs/webapi/file-system-access-api.md](../../docs/webapi/file-system-access-api.md)), which becomes the tab's `file`.

## How it works

- `<uuid>/?<args>` serves the page. `web/js/main.js` ties together the drawing and its undo history (`drawing.js`), the view (`view.js`), what a drag does (`gestures.js`), the selection (`selection.js`), the mouse pointer (`pointer.js`) and the canvas (`renderer.js`), which redraws the vectors at every zoom.
- **Saving.** The page sends each change to the app within a moment (`sync.js`). The app's `document` (`document.go`) puts it in the tab's draft at once and in the file at intervals. It knows which version of the file the drawing grew from, and never writes over another; the page settles that with the user.
- **Drafts** (`drafts.go`), in `~/.deepscape/draw/<draft>.json`, keep the view and whatever no file has yet — all of an untitled drawing — through a reload, suspension, crash or relaunch. The `draft` arg ties one to its tab; a duplicated tab gets a copy. The undo history isn't kept. Drafts of closed tabs stay in the folder.
- **Changed args** arrive as the stdin `args` event. For another `file` the page sends its last changes and reloads (`pluginkit.ArgsChanged`). An untitled drawing given a file that doesn't exist moves into it.
