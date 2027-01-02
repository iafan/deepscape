# Window Composition

A Deepscape window is built from three kinds of pieces — tabs, groups and splits — that fit inside
each other. This page explains each one, starting from the smallest.

## Tabs

A **tab** holds one thing:

- a **web page**,
- a **terminal**,
- a **plugin app**, such as the file browser or the Markdown preview,
- a **New Tab**, waiting for you to decide — press **B** for a browser, **T** for a
  terminal, **L** to find a [reusable layout](reusable-layouts.md), **A** to find an installed app,
  **⌘O** to load a saved layout from a file, or **⌘V** to open a copied web address, file path or
  layout,
- or a **layout** of its own, described below in [A tab can hold a layout](#a-tab-can-hold-a-layout).

A tab’s label follows its content — a web page’s title, for example. To give it a fixed name, use
**Edit…** on the tab menu (right-click the tab), or double-click the tab. Clearing the name there
makes the label follow the content again.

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
- **Hide toolbar** — for a group whose single tab is a page, terminal or app. A group with two or more
  tabs always shows its tab bar, so you can always reach its tabs. A group that only wraps other
  content has [**Unwrap Group**](changing-layout.md#wrapping-and-unwrapping) instead.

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
- Closing the last tab in a group removes the group, and the other groups in the same split take its
  space — or closes the window if it was the only group.
- **Close Group** on the group menu closes a group with all its tabs. It isn’t available while the
  window has only one group.
- A group that is a tab’s whole layout has no groups beside it to take its space. Closing its last
  tab, or using **Close Group** on it, turns that tab into a New Tab. If you’d named the tab, it keeps
  its name.

A split left with a single group disappears, so splitting a group and then closing the new half
returns the window to the shape it had before.

To leave a New Tab in the group’s place when its last tab closes, turn on **Settings → Tab
Management → Keep the window open on last tab close** (off by default). Closing that New Tab then
removes the group, or closes the window if it was the only group. With this setting on, the
window’s close button also leaves the window open: it closes every tab and leaves one New Tab.

### Confirming before closing several tabs

Some actions close many tabs at once: the window’s close button, closing a tab that holds a layout,
and **Close Group** (or **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> X**,
where the image is the [leader key](keyboard-navigation.md), ⌥ Esc by default). When one of them
would close two or more tabs with content, Deepscape asks for confirmation first. Turn this off with
**Settings → Tab Management → Ask before closing several tabs at once** (on by default).

A tab has content if it’s a terminal, an app, or a browser tab with a page. A blank New Tab
doesn’t count. Detached tabs don’t count either, since closing them returns them to where they came
from. Closing a single tab never asks, including the last tab of a window.

Quitting asks too when open privacy windows hold two or more tabs with content: privacy windows
aren’t restored at the next launch, and every other window is.

Whether or not you confirmed, closing a window, tab or group can be undone with layout undo.

Next: [Multiple Windows and Desktops](windows-and-desktops.md)
