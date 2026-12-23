# Terminal Keyboard Shortcuts

Keys go straight to the program running in the terminal, except for Deepscape’s menu shortcuts
and the leader key (<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16">, ⌥ Esc by default). Layout commands are reached through the leader
key, so they don’t take keys a terminal program uses.

## Deepscape

| Shortcut | Action |
|---|---|
| ⌘T, then T | New terminal tab |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> T | New terminal window |
| ⌘C / ⌘V | Copy / paste |
| ⌘F | Search the scrollback |
| ⌘G / ⌘⇧G | Next / previous match |
| ⌘E | Search for the selected text |
| ⌘= / ⌘- / ⌘0 | Bigger / smaller / default font size |
| ⌘-click | Open the link under the pointer |
| ⌘⇧-click | Open a link inside a full-screen program that captures the mouse |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> / | The terminal’s context menu at the pointer |
| <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> N | Letter hints for opening the links on screen (see [Vim-like navigation](../browser/vim-like-navigation.md#in-a-terminal)) |
| Enter | Run a waiting command from its card |

## Terminal

These come from the terminal engine:

| Shortcut | Action |
|---|---|
| ⌘K | Clear the screen and scrollback |
| ⌘↑ / ⌘↓ | Jump to the previous / next prompt (needs shell integration) |
| ⌘Home / ⌘End | Scroll to the top / bottom |
| ⌘Page Up / ⌘Page Down | Scroll a page up / down |
| ⌘← / ⌘→ | Move to the start / end of the line |
| ⌘⌫ | Delete to the start of the line |

## Option as Alt

With **Settings → Terminal → Option key as Alt** at **Auto** (the default), the terminal decides
from your keyboard layout whether Option types special characters (ø, ∂, …) or acts as Alt.
**Both**, **Left** or **Right** make those Option keys always act as Alt — for word jumps in shells or Meta bindings in editors — or turns it
**Off**. An Option key acting as Alt doesn’t type special characters.

## Leader keys

All the layout keys — moving between panes, splitting, resizing windows — work from a terminal
just as anywhere else. See [Spatial keyboard navigation and resizing](../layouts/keyboard-navigation.md).

Next: [Automation](../automation/README.md)
