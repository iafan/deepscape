# Spatial Keyboard Navigation and Resizing

The commands on this page all start with one key combination, the leader key. This page explains what
it is, how to set it up, and then what you can do with it: move between panes and windows, and
resize and place windows.

## The leader key

Web pages and terminal programs use a lot of keys for themselves. A terminal editor needs ⌃W, a web
app may use ⌘K, and almost every key with a modifier means something to some program. If Deepscape
claimed those keys for its own commands, it would take them away from the program you’re using.

So Deepscape puts all its layout commands behind a single combination, the **leader key**. You press
the leader key first, and the keys that follow are read as Deepscape commands instead of being sent
to the page or terminal. When you let go, keys go back to the program as usual.

In these docs and in Deepscape’s menus, the leader key is shown as a circle with its top half
filled: <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16">. “<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> T” means “press the leader key, then T” — the File menu’s
**New Terminal Window (<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> T)** is that command.

### Choosing the leader key

The leader key is a modifier together with **Esc**. **Settings → Leader Key → Leader key
combination** offers three:

- **⌥ Esc** — the default,
- **⌘ Esc**,
- **⌃ Esc**.

On macOS 26 and later, ⌘ Esc is also the system shortcut for **Game Overlay**, and macOS takes the key
before Deepscape sees it. To use ⌘ Esc, turn off **Game Overlay** under **System Settings → Keyboard →
Keyboard Shortcuts… → Mission Control**.

The rest of this page assumes the default, ⌥ Esc.

### Using it

Try opening a terminal window:

1. Hold **⌥** and press **Esc**. A small <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> appears in the top-left corner of the screen, and the
   focused window is outlined. You’re now in **command mode**.
2. Keep holding ⌥ and press **T**. A new terminal window opens.
3. Let go of ⌥. Command mode ends.

While you hold the modifier you can press as many command keys as you like — for example, several
arrows in a row to walk across panes. Releasing the modifier, or pressing **Esc**, ends command mode.

If holding the modifier is awkward, use **sticky mode**: press **Esc** a second time right after the
leader key (within 0.2 seconds). The <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> indicator turns fully opaque and command mode stays on after
you let go, so you can press command keys one at a time. Press **Esc** to leave.

Switching to another app — or a command that opens something in one, such as a file in Finder —
also ends command mode, sticky or not.

## Moving focus

With command mode on, the arrow keys move focus to the nearest pane or window in that direction:

| Keys | Action |
|---|---|
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ← → ↑ ↓ | Focus the nearest pane or window in that direction |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ⌫ | Go back to the previously focused tab; press again to return |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> [ or <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ⇧Tab | Previous tab in the focused group |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ] or <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> Tab | Next tab in the focused group |

The arrows treat every pane of every window on every display as one grid. A pane in a split is a
target just like a whole window, so the same keys take you from the left half of a split to the
window beside it, or to a window on another display. Helper windows such as **Show Tree** and
**About** are part of the grid too.

While a dialog such as **Edit…** is open on a window, that dialog is the window's only target: the
arrows land on it, and its window's panes are skipped until you close it. You can still navigate
away to other windows and come back to the dialog. While the dialog is focused, only navigation,
window resizing and opening a new window work; leader commands that act on tabs and panes, such as
closing a group or splitting, do nothing until it closes.

Navigation remembers where you came from: going right and then left returns you to the pane you
started in, even if another pane sits closer to the left.

The focused pane is outlined while you navigate. Turn the outline off with **Settings → Window
Appearance → Highlight when navigating**.

## Resizing and placing windows

Holding **⇧** in command mode switches the arrows from moving focus to resizing the focused window.

For example, to put the focused window on the left half of the screen:

1. Hold ⌥, press **Esc**, then also hold **⇧**. The window is outlined at its current size.
2. Press **←**. The outline jumps to the left two-thirds of the screen. Press **←** again for the left
   half.
3. Release **⇧**. The window moves into the outline.

Each key only moves the outline; the window itself changes when you release ⇧. Leaving command mode
while ⇧ is still held — releasing ⌥, or pressing Esc — cancels, and the window stays as it was.

| Keys (with ⇧ held) | Frames the window… |
|---|---|
| ← → ↑ ↓ | Against that edge of the screen. Pressing the same arrow again cycles through ⅔, ½ and ⅓ |
| Two arrows together (↑←, ↑→, ↓←, ↓→) | As the quarter of the screen in that corner |
| F | Across the whole screen |
| 1 – 8 | On that display, in the same proportions |

With more than one display connected, holding ⇧ also shows each other display’s number in its
middle. Press the number to send the window there: a window filling the left half of one display
fills the left half of the other. The arrows, corners and F then work on that display. Displays are
numbered from 1, starting with the one that shows the menu bar.

For a corner, press both arrows at once — within about 40 ms of each other, both held down together.
Otherwise they count as two separate edge presses.

## Other leader keys

The leader key also reaches the rest of Deepscape’s layout commands:

| Keys | Action |
|---|---|
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> \ | Split the focused tab side by side |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> - | Split the focused tab stacked |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> X | Close the focused group |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> Enter | Pop the focused tab out into its own window |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> Z / <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ⇧Z | Undo / redo a layout change |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> B / <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> T | New browser / terminal window |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ' | Open the window menu |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> / | Open the focused content’s own context menu, as a right-click on it would |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> N | Label everything clickable on the page with letter hints (see [Vim-like navigation](../browser/vim-like-navigation.md)) |

Which key runs which command can be changed — see [Common keyboard
shortcuts](../look/keyboard-shortcuts.md).

Next: [Changing the Layout](changing-layout.md)
