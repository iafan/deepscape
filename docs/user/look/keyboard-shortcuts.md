# Common Keyboard Shortcuts

Deepscape’s shortcuts come in two kinds:

- **Standard macOS shortcuts**, such as ⌘N for a new window or ⌘F to find, work as they do in
  other apps.
- **Leader key commands** handle everything about the layout — moving between panes, splitting,
  resizing windows. They start with the leader key, shown as <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> (⌥ Esc by default), so they
  don’t take keys away from web pages and terminal programs. [Spatial keyboard navigation and
  resizing](../layouts/keyboard-navigation.md) explains how the leader key works.

## Standard shortcuts

### App, windows and tabs

| Shortcut | Action |
|---|---|
| ⌘, | Settings |
| ⌘N | New window |
| ⌘⇧N | New privacy window |
| ⌘T | New tab in the focused group |
| ⌘W | Close window |
| ⌘P | Print the focused web page |
| ⌘M | Minimize |
| ⌘H / ⌥⌘H | Hide Deepscape / hide other apps |
| ⌘Q | Quit |

### Editing and finding

| Shortcut | Action |
|---|---|
| ⌘Z / ⌘⇧Z | Undo / redo text editing |
| ⌘X / ⌘C / ⌘V | Cut / copy / paste |
| ⌥⌘⇧V | Paste as plain text |
| ⌘A | Select all |
| ⌘F | Find in the focused tab |
| ⌘G / ⌘⇧G | Next / previous match |
| ⌘E | Find the selected text |

### Viewing

| Shortcut | Action |
|---|---|
| ⌘R | Reload the tab |
| ⌥⌘R | Reload, bypassing the cache |
| ⌃⌘R | Recycle the tab: reload it in a fresh process, keeping its place (see [Memory-based alerts and suspension](../technical/memory.md)) |
| ⌘= / ⌘- / ⌘0 | Zoom in / zoom out / actual size |

## Leader key commands

Press the leader key, keep holding its modifier, and press:

| Keys | Action |
|---|---|
| ← → ↑ ↓ | Focus the nearest pane or window in that direction |
| ⌫ | Go back to the previously focused tab |
| [ / ] or ⇧Tab / Tab | Previous / next tab |
| \ / - | Split the focused tab side by side / stacked |
| X | Close the focused group |
| Enter | Pop the focused tab out into its own window |
| Z / ⇧Z | Undo / redo a layout change |
| B / T | New browser / terminal window |
| ' | Window menu |
| / | Context menu of the focused content |
| N | Click links and buttons by typing letter hints (see [Vim-like navigation](../browser/vim-like-navigation.md)) |
| hold ⇧, then arrows, F or 1–8 | Resize, fill or move the focused window (see [Resizing and placing windows](../layouts/keyboard-navigation.md#resizing-and-placing-windows)) |

## Changing the leader key commands

The leader key itself is chosen in **Settings → Leader Key → Leader key combination**: ⌥ Esc (the
default), ⌘ Esc or ⌃ Esc.

Which key runs which command is defined in a JSON file, the **keymap**. To change it:

1. Copy the built-in keymap,
   `Deepscape.app/Contents/Resources/resources/keyboard/keyboard.json`, to
   `~/.deepscape/keyboard.json`.
2. Edit the copy.
3. Quit and reopen Deepscape. The keymap is read at launch.

The keymap is organized in **layers**. A layer is a set of key bindings that’s active at a given
moment: the `leader` layer is active as soon as you press the leader key, and holding ⇧ on top of it
switches to the `shift` layer — that’s why the arrows move focus normally and resize with ⇧ held.
Within a layer, `keypress` lists the keys that run a command when pressed:

```json
"layers": {
  "leader": {
    "keypress": {
      "b": { "command": "window.new.browser", "description": "Open a new browser window." },
      "t": { "command": "window.new.terminal", "description": "Open a new terminal window." }
    }
  }
}
```

To move “new browser window” from B to W, change the `"b"` key to `"w"`. The command names are the
ones already in the built-in keymap.

When `~/.deepscape/keyboard.json` exists, it replaces the built-in keymap entirely — it isn’t merged
with it key by key — so start from a full copy. An entry naming a command Deepscape doesn’t know is
skipped and noted in the [session log](../storage/session-log.md); the rest of the keymap still
loads. Delete the file to go back to the built-in keymap.

Next: [Theme Support](themes.md)
