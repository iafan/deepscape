# Window Composition

A Deepscape window is built from three kinds of pieces — tabs, groups and splits — that fit inside
each other. This page explains each one, starting from the smallest.

## Tabs

A **tab** holds one thing:

- a **web page**,
- a **terminal**,
- a **plugin app**, such as the file browser or the Markdown preview,
- a **New Tab** chooser, waiting for you to decide — press **B** for a browser, **T** for a
  terminal, **⌘O** to load a saved layout from a file, or **⌘V** to paste one,
- or a **layout** of its own, described below in [A tab can hold a layout](#a-tab-can-hold-a-layout).

A tab’s label follows its content — a web page’s title, for example. To give it a fixed name, use
**Edit…** on the tab menu (right-click the tab). Clearing the name there makes the label follow the
content again.

Tabs you open on the spot show a close button (✕) when you point at them. Tabs you’ve set up
deliberately don’t: one you’ve named, a browser tab with a starting URL, or a terminal with a
command. That way a stray click can’t close them. Use **Close Tab** on the tab menu instead.

## Groups

A **group** is a tab bar together with its tabs — what a whole window is in most other apps. Only
one of a group’s tabs is shown at a time, and any kind of tab can sit in any group.

Each group has its own menu: right-click an empty spot on its tab bar. Everything on that menu acts
on that group alone — opening a new tab in it, splitting it, closing it, and changing its tab bar:

- **Toolbar size** — Large, Compact or Tiny.
- **Toolbar position** — Top, Bottom, Left or Right. Left and right show the tabs as a sidebar;
  drag the sidebar’s edge to change its width.
- **Hide toolbar** — available while the group has a single tab. A group with two or more tabs
  always shows its tab bar, so you can always reach its tabs.

## Splits

A **split** places two or more groups next to each other, with a draggable divider between each
pair. Deepscape calls a side-by-side split (left and right) **horizontal**, and a stacked split
(top and bottom) **vertical**.

Splits nest. The example in [Working with Layouts](README.md) is one horizontal split with two
groups; split the right group vertically and the window has three groups:

```
┌──────────────────┬──────────────────┐
│ [Docs] [App]     │ [Server]         │
│                  │                  │
│                  ├──────────────────┤
│                  │ [Shell]          │
│                  │                  │
└──────────────────┴──────────────────┘
```

Each group still switches its own tabs. A split never shows tabs itself — it only arranges groups.

## A tab can hold a layout

A tab can hold a group or a split instead of a single page. Switching to that tab then shows the
whole arrangement inside it, and switching away hides it again.

This lets one tab bar hold several complete workspaces. For example, a window’s tabs could be
**Website** and **Backend**: the Website tab holds a browser beside a terminal, and the Backend tab
holds two terminals stacked. Clicking between the two tabs swaps the entire layout below the tab
bar.

A tab that holds a layout is labeled like any other tab; **Edit…** on it changes only its label.
[Changing the layout](changing-layout.md) shows how to create one.

## Closing things

- Closing a tab selects the tab to its left.
- Closing the last tab in a group removes the group, and the groups beside it take its space.
  Closing the last tab in the window closes the window.
- **Close Group** on the group menu closes a group with all its tabs. It isn’t available while the
  window has only one group.
- A group that is a tab’s whole layout has no groups beside it to take its space. Closing its last
  tab, or using **Close Group** on it, turns that tab into a New Tab.

A split left with a single group disappears, so splitting a group and then closing the new half
returns the window to the shape it had before.

To keep groups and windows open when their last tab closes, turn on **Settings → Tab Management →
Keep the window open on last tab close**. Closing a group’s last tab then leaves a New Tab in its
place; closing that New Tab removes the group, or closes the window if it was the only one.

Next: [Multiple Windows and Desktops](windows-and-desktops.md)
