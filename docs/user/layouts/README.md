# Working with Layouts

Most browsers and terminals give each window one row of tabs. When you want two things side by
side — documentation next to a terminal, a web app next to its server logs — you arrange separate
windows by hand, and arrange them again whenever something moves.

Deepscape builds the arrangement into the window. A window is divided into **groups**, each with
its own row of tabs, placed side by side or stacked. A tab can hold a web page, a terminal or a
plugin app — or another arrangement of groups, so switching tabs can switch a whole layout. And
the same ideas stretch across several windows and displays.

For example, a window for working on a website might look like this:

```
┌──────────────────────────────┬──────────────────────────────┐
│ [Docs] [App]                 │ [Server] [Shell]             │
│                              │                              │
│   the web app, in a          │   a terminal running the     │
│   browser tab                │   dev server                 │
│                              │                              │
└──────────────────────────────┴──────────────────────────────┘
```

Two groups sit side by side. The left one has two browser tabs, Docs and App; the right one has
two terminal tabs. Each group switches tabs on its own.

## In this section

- [Window composition](window-composition.md) — what groups, tabs and splits are, and how they
  nest.
- [Multiple windows and desktops](windows-and-desktops.md) — when to use another window instead
  of a split, and how windows behave across displays and macOS desktops.
- [Spatial keyboard navigation and resizing](keyboard-navigation.md) — the leader key, moving
  between panes and windows, and snapping windows into place from the keyboard.
- [Changing the layout](changing-layout.md) — splitting, wrapping, moving and detaching.
- [Undo, export and copy](undo-and-layout-files.md) — taking back layout changes, and saving or
  sharing a layout as a file.
- [Reusable layouts](reusable-layouts.md) — making the same tab for another project.
- [Keeping a tab in a file](synced-tabs.md) — closing a project’s tab and getting it back later.

## Where the layout commands are

Each level of a window — the window itself, a split, a group, a tab — has its own context menu:

| Menu | Where to right-click |
|---|---|
| **Window menu** | The strip along the window’s top edge |
| **Split menu** | The divider between two panes |
| **Group menu** | An empty spot on a group’s tab bar |
| **Tab menu** | A tab |

The window menu also has **Current split**, **Current group** and **Current tab** submenus, which
repeat the menus of whatever is focused. While you point at a split, swap, wrap or close item in any
of these menus, Deepscape outlines the area it would affect.

Most of these commands also have keyboard shortcuts that start with the **leader key** (⌥ Esc by
default), shown as <img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> — for example, **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> T** opens a terminal window. [Spatial keyboard navigation and resizing](keyboard-navigation.md)
explains how it works.

Next: [Window Composition](window-composition.md)
