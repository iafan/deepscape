---
website-description: The leader key, command mode, and every keyboard shortcut.
---

# Keyboard Shortcuts

## Leader Key (􀪗)

The leader key activates command mode — a vim-style shortcut layer that won't conflict with terminal or browser key bindings. Press **modifier + Esc** to activate it (indicated by the 􀪗 symbol throughout the docs and menus).

The modifier key is configurable in Settings under **Leader Key** — choose between Option (default), Command, or Control.

On macOS 26 (Tahoe) and later, **⌘ Esc** is also the system shortcut for **Game Overlay**, which intercepts it before Deepscape sees it. To use ⌘ Esc as the leader key, open **System Settings → Keyboard → Keyboard Shortcuts… → Mission Control** and uncheck **Game Overlay** — or pick a different modifier. Settings shows this reminder while ⌘ Esc is selected.

Once active, a small indicator appears in the top-left corner (at 60% opacity). Keep holding the modifier and press a follow-up key to execute an action. You can chain multiple commands as long as the modifier is held. Releasing it exits command mode. Pressing **Esc** while in command mode also cancels immediately.

### Sticky Mode

Press **Esc** twice in quick succession (within 200ms) to enter sticky mode. The indicator becomes fully opaque with a larger symbol to show sticky mode is active. In sticky mode, command mode stays enabled even after releasing the modifier — you can press action keys without holding anything. Press **modifier + Esc** again to exit sticky mode.

## Shortcuts

| Shortcut | Action |
|---|---|
| ⌘ N | Open a new window |
| ⌘ , | Open Settings |
| ⌘ P | Print the focused browser page (File → Print…; disabled for terminals) |
| 􀪗 B | Open a new browser window (about:blank) |
| 􀪗 T | Open a new terminal window |
| 􀪗 Enter | Detach the active tab's content into its own focused window (sized to a configurable percentage of the screen, centered). The tab's spot shows a "Content is open in another window" placeholder with **Show** and **Bring it back**. Closing the detached window (or its tab) brings the content back too; pressing this again on the placeholder re-focuses the detached window. |
| 􀪗 ← | Focus the nearest window to the left |
| 􀪗 → | Focus the nearest window to the right |
| 􀪗 ↑ | Focus the nearest window above |
| 􀪗 ↓ | Focus the nearest window below |
| 􀪗 [ | Switch to the previous tab in the active tab bar |
| 􀪗 ] | Switch to the next tab in the active tab bar |
| 􀪗 ⌫ | Toggle between the two most recently focused panes |
| 􀪗 \ | Split the active tab's content side by side (left/right) |
| 􀪗 - | Split the active tab's content stacked (top/bottom) |
| 􀪗 x | Close the active group |
| 􀪗 N | Label every clickable target in the active browser tab with a letter hint; type the letters to click it (see below) |
| 􀪗 Z | Undo the last layout change (tab move/reorder, split/close, rename) |
| 􀪗 ⇧Z | Redo the last undone layout change |
| 􀪗 ⇧← | Resize the active window to the left (see below) |
| 􀪗 ⇧→ | Resize the active window to the right |
| 􀪗 ⇧↑ | Resize the active window to the top |
| 􀪗 ⇧↓ | Resize the active window to the bottom |
| 􀪗 ⇧↑← | Resize the active window to the top-left quarter (press both arrows together) |
| 􀪗 ⇧↑→ | Resize the active window to the top-right quarter |
| 􀪗 ⇧↓← | Resize the active window to the bottom-left quarter |
| 􀪗 ⇧↓→ | Resize the active window to the bottom-right quarter |
| 􀪗 ⇧F | Expand the active window to fill the screen |
| 􀪗 ⇧1…8 | Move the active window to another display, keeping its proportions |

### Window resizing

While leader mode is active, **hold Shift** and the active window is framed at its current
size, so you can see what you are resizing from. Then **press an arrow** to frame the window
against that edge of the screen: ← and → give a left- or right-aligned column spanning the
full height, ↑ and ↓ a top- or bottom-aligned band spanning the full width. Each press
cycles the size through **2/3 → 1/2 → 1/3** of the screen. Only a target frame is drawn as
you press — the window is resized to it **when you release Shift**. Leaving leader mode
(Esc, or releasing the leader key) while Shift is still held cancels: the frame disappears
and the window is left as it was.

**Press two arrows together** — one vertical and one horizontal (↑+←, ↑+→, ↓+←, ↓+→) — to
frame a **quarter** of the screen pinned to that corner. The two keys must be pressed within
a short window (~40ms) to read as a chord rather than two separate edge resizes; both are
held down at once, before either is released. Like the single-edge resizes, the quarter is
only previewed until you release Shift, and leaving leader mode mid-gesture cancels it.

**Press F** (with Shift still held) to frame the window across the **whole screen**. It
previews and commits like the others — released Shift applies, leaving leader mode cancels.

**Moving to another display.** With more than one display connected, holding Shift also
shows each other display's number in a small frame at its center. **Press that number** to
frame the window on that display, taking up the same share of it and in the same place — a
window filling the left half of one display fills the left half of the other. The frame
moves there and the badges update; keep pressing arrows, chords, or F to resize it on its
new display. Like every resize, the window moves only when you release Shift, and leaving
leader mode cancels. Displays are numbered from 1, starting with the one that shows the
menu bar.

### Keyboard hint navigation

In a browser tab, with leader mode active, **press N** to label every link, button, and
clickable element on the page with a one- or two-letter hint. This switches into a navigation
layer — keep the leader key held and **type the letters** to activate a target. A single-letter hint fires on the first key; a two-letter hint after the second. As
you type, hints that no longer match fade out. **Backspace** deletes the last letter. Text
fields are focused rather than clicked, with the caret placed at the end. **Hold Shift** as you
type the final letter of a link's hint to open it in a new tab instead of navigating the current
one (non-link targets still activate normally). Activating a target returns you to leader mode;
**press N again** to dismiss the hints without activating anything, and **releasing the leader key
or pressing Esc** exits, as everywhere else.

Hints cover anything that behaves like a control — links, buttons, form fields, elements with
an `onclick` or a button/link/menu role, and anything the page styles with a pointer cursor
(which is how buttons built as plain `<div>`s are caught), including controls inside embedded
frames (`<iframe>`s). Only targets currently visible on screen are labelled — scrolling the page
(or a scrollable area within it) hides the hints while you move and re-labels the newly visible
controls once you stop. Toggle the feature in **Settings → Keyboard hint navigation**; it applies
to newly loaded pages.

Panes tile a window's content (see [Split Views](configuration-files.md)). For
spatial navigation (the arrow keys), every pane behaves like an independent
window — you move across panes and windows as one grid. Helper windows such as
the Layout Tree and About windows join the same grid, so the arrow keys move
into and out of them too. The `[` and `]` keys stay within the focused pane's
tab bar, switching between its tabs.

Undo/redo (􀪗 Z / 􀪗 ⇧Z), also at the top of the **Layout** menu, cover layout
*structure* across the whole app on a single shared stack (not per-window). Undoable
changes include tab moves and reorders, splits and pane closes, tab renames, changing a
blank chooser tab into a browser or terminal, opening or closing a tab, and whole-window
changes: **opening or closing a window, and detaching a tab into its own window** — undo
restores the window (or moves the tab back). Undo/redo never navigate a browser or reset
a terminal's directory: a surface keeps its live view and current content across an undo
(changing a tab's *type* is the exception, since that replaces the view). Undoing a
*close* (a pane, tab, or window) restores the closed surfaces' full live content only if
done within ~60 seconds; after that they come back as fresh views. Changes made while
restoring the previous session at launch aren't recorded.
