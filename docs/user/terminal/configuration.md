# Terminal Configuration Options

Terminals are configured entirely from Deepscape — there are no Ghostty config files to edit. A
standalone Ghostty install’s configuration is ignored, so terminals look and behave the same on
every machine.

## Settings (⌘,)

- **Terminal** — padding, scrollback size, trackpad and mouse-wheel scroll speed, cursor shape and
  blinking, which Option keys act as Alt, copy on select, clipboard safety, command-finished
  notifications, and link highlighting in full-screen programs.
- **Theme → Terminal style** — Light, Dark or Inherit for terminals in general (see [Mixed light
  and dark themes](../look/mixed-light-and-dark.md)).

Colors and fonts come from the theme and typography preset in use, and are changed in **Deepscape →
Edit Theme** (see [Theme support](../look/themes.md)):

- **Theme → Terminal** — the cursor and the 16 ANSI colors. Background, foreground and selection
  colors are under **Main** and **Selection**.
- **Typography → Terminal** — font size, weight and line height. The font itself is the first
  family in **Fonts → Monospace font**; if it isn’t installed, terminals use the built-in
  JetBrains Mono. The weight applies only to variable fonts.

Changes apply to open terminals right away, except padding and scrollback size, which apply to new
terminal tabs.

## Per tab

Right-click a terminal tab:

- **Edit…** — its command, initial working directory, auto-run and title (see [Pinned tabs with
  pre-configured commands](pinned-tabs.md)).
- **Style** — Light, Dark or Inherit for this terminal alone.

**View → Zoom In / Zoom Out / Actual Size** (⌘= / ⌘- / ⌘0) change the focused terminal’s font size
without touching the setting. The tab keeps its zoom across restarts.

## Environment

Deepscape sets a few environment variables in each terminal — `TERM_HOST` and `BROWSER` always,
`DS_PATH` and `DS_FOLDER_ID` in a project window, and `DS_PORT_BASE` in a tab with its own ports.
They’re described in [Environment variables](README.md#environment-variables). Everything else comes
from your shell’s own startup files.

Next: [Terminal Keyboard Shortcuts](keyboard-shortcuts.md)
