# Multiple Windows and Desktops

A split keeps things together: its groups move, resize and stay in view as one window. That suits
things you use together, like an app beside its logs. Separate windows suit things you want to
place independently — on different displays, on different macOS desktops (Spaces), or at different
sizes on one screen.

Both work with the same keyboard navigation: the keys that move focus between two groups of a
split also move it between two windows, even on different displays (see [Spatial keyboard
navigation and resizing](keyboard-navigation.md)).

## Opening windows

| Shortcut | Opens |
|---|---|
| ⌘N | A new window with a tab type selector (see below) |
| ⌘⇧N | A new privacy window (see [Privacy mode](../browser/privacy-mode.md)) |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> B | A new browser window |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> T | A new terminal window |

<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> is the leader key, ⌥ Esc by default.

What ⌘N opens is set in **Settings → Tab Management → New windows open with**: **Ask each time**
(the default), which shows a tab type selector to pick a browser, a terminal or an app, or always a
browser or a terminal. The same applies to the window that opens when you click Deepscape’s Dock
icon with no window on screen.

New windows open at the position and size set in **Settings → Default Window Geometry**, given as
percentages of the screen. By default a new window is half the screen’s width and height, centered.

## Turning a tab into a window

There are two ways:

- **Drag the tab off its tab bar** and drop it anywhere except on a tab bar. A new window opens
  where you dropped it.
- **Pop it out with <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> Enter.** The focused tab opens in a centered window sized by
  **Settings → Detached Window → Size** (95% of the screen by default). Its old place shows a
  placeholder, *Content is open in another window*, with **Show** to bring that window forward and
  **Bring it back** to return the tab (or double-click anywhere on the placeholder). Closing the
  popped-out window also returns the tab.
  Pressing <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> Enter again on the placeholder raises the popped-out window.

Popping out suits a quick closer look — reading a long page at full size, say — when you want the
tab back in its place afterwards.

## Several displays

Deepscape remembers where each window sits on every display it has been on, as macOS does for
other apps:

- When you move or resize a window, Deepscape records its position on that display. Dragging it to
  another display makes that display its first choice.
- When a display is disconnected, its windows move to one that’s still connected. When it’s
  connected again, they move back to where they were on it.
- A window you move while its display is disconnected stays where you put it.

To send a window to another display from the keyboard, hold **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ⇧** and press the display’s number.
The window keeps its proportions: a window filling the left half of one display fills the left half
of the other.

## Desktops (Spaces)

Along with its position, each window remembers which desktop of its display it was on. After a
restart, windows go back to their desktops, including desktops you aren’t looking at, without
switching you there. If a window’s desktop has been deleted, it opens on the display’s current
desktop.

Clicking Deepscape’s Dock icon brings forward the Deepscape windows on the current desktop, or opens
a new window if there are none. macOS may also switch your other displays to desktops that hold
Deepscape windows. To keep each display on its current desktop, turn off **System Settings →
Desktop & Dock → Mission Control → When switching to an application, switch to a Space with open
windows for the application**.

## Keeping a window in view

**Always on top** on the window menu (right-click the window’s top edge) keeps the window above all
others — for a dashboard or a video you want to keep watching while you work.

## Gaps between windows

When Deepscape places a window for you — from the keyboard or from a layout file — it shrinks the
window by **Settings → Window Appearance → Window inset** on every side. The default, 1 pt, places
windows edge to edge without overlapping. Larger values leave visible gaps; 0 makes the windows’
1 pt outlines overlap.

Next: [Spatial Keyboard Navigation and Resizing](keyboard-navigation.md)
