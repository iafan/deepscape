# Undo, Export and Copy

A layout takes some effort to build. This page covers two ways to protect that effort: undoing a
change you didn’t mean to make, and saving a layout to a file so you can reopen or share it.

## Undo and redo

Suppose you close a group by mistake. Press **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> Z** (<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> is the leader key, ⌥ Esc by
default) and the group comes back, with its tabs where they were. **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> ⇧Z** redoes. Both are also
at the top of the **Layout** menu. ⌘Z is left for undoing text edits.

Undo covers changes to the arrangement of your windows:

- moving, reordering, detaching and duplicating tabs,
- splitting, wrapping and closing,
- renaming a tab,
- changing a tab bar’s size, position or visibility,
- turning a New Tab into a browser, terminal or app,
- opening and closing windows.

One history covers every window, so you can also bring back a closed window or return a detached
tab to where it came from. Several changes made in quick succession, such as the steps of one drag,
count as one.

Undo changes only the arrangement. A web page stays on the page it shows now, and a terminal stays
in its current folder.

A closed tab or window that you bring back within about a minute returns with its page or shell
still running. After that it reopens fresh. A tab that was on a call (using the microphone or
camera) always reopens fresh, so a call doesn’t stay connected in the background after you close it.

Selecting tabs, resizing splits and moving windows aren’t recorded. The history holds the last 100
changes and starts empty each time Deepscape launches.

## Saving a layout to a file

Any layout can be saved as a JSON file and opened again later — on the same Mac or another one. What
you save depends on which menu you use:

| To save | Use | Where it can go |
|---|---|---|
| One tab, with any layout inside it | Right-click the tab, then **Layout** | **Export…** (a file) or **Copy** (the clipboard) |
| A window, with its size and position | Right-click the window’s top edge, then **Layout** | **Export…** or **Copy** |
| The session: all open windows | **Layout** in the menu bar | **Export…** |

For example, to give a colleague your setup for a project, right-click its tab, choose **Layout →
Copy** and paste the text into a message. They copy it, open a New Tab and press **⌘V** to get the same
tab.

The saved layout records where each web page is and which folder each terminal is in, so it reopens
where you left off. Relative paths inside a layout resolve against the file’s folder (or your home
folder, for a pasted layout), so a layout can travel together with the files it opens.

## Opening a saved layout

Opening a layout adds to what’s open and never closes anything.

**As a tab:** on a **New Tab**, press **⌘O** to pick a file or **⌘V** to paste a copied layout. It opens
in place of the New Tab. **⌘V** also opens a copied web address or file.

**As windows:** choose **Layout → Import…** and pick a file:

- a **window** opens as a new window — a copy, even if the original window is still open;
- a **tab** opens as the only tab of a new window;
- a **session**’s windows open next to the ones already open. If the file contains a window that’s
  still open (because it was exported from this session), that window is updated to match the file
  instead.

A window’s layout can also be opened as a tab: its content becomes that tab’s content. If the window has
a single tab, that tab is what opens. The window’s size and position are kept only with **Import…**.

To reuse a tab’s layout in another project, save it as a [reusable layout](reusable-layouts.md) instead: an
exported one keeps pointing at the original folders.

Saved layouts use the same format as Deepscape’s session file and project configurations, described
in [Session / layout config file format](../technical/config-file-format.md).

## Seeing the structure

**Layout → Show Tree** opens an outline of every window and the groups, splits and tabs inside it,
with each group’s selected tab highlighted. It updates as you change the layout.

Next: [Reusable Layouts](reusable-layouts.md)
