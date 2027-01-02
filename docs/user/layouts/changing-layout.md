# Changing the Layout

Every layout starts as a window with one group. You build it up from there by splitting groups,
nesting layouts inside tabs, and moving tabs where you want them. Each of these is a menu command,
and the menu you use decides what it acts on:

- the **group menu** (right-click an empty spot on a tab bar) acts on the whole group,
- the **tab menu** (right-click a tab) acts on that one tab,
- the **split menu** (right-click a divider) acts on the whole split.

[Window composition](window-composition.md) explains what groups, tabs and splits are.

## Splitting a group

Suppose a window shows a browser group, and you want a terminal beside it:

1. Right-click an empty spot on the tab bar and choose **Split Horizontally**.
2. The group keeps the left half. A new group with a New Tab opens on the right and takes focus.
3. Press **T** to make it a terminal.

**Split Vertically** does the same with the new group below.

The new group copies the original’s tab bar size and visibility.

A split always divides the group you used it on, in half. In a window with two equal columns, splitting
the left one horizontally gives two quarter-width columns and leaves the right one as it was. Closing
the new group gives its space back to the group it was split from.

From the keyboard, **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> \\** splits the focused tab side by side and **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> -** stacks it
(<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> is the leader key, ⌥ Esc by default; see [Spatial keyboard navigation and
resizing](keyboard-navigation.md)).

## Splitting a tab

The tab menu has the same split commands. What they do depends on the tab:

- **A tab alone in its group, with no name of its own**: the group is split, as above.
- **A tab with other tabs beside it, or one you’ve renamed**: the split goes inside the tab. The tab’s
  content moves into one half, and a New Tab opens in the other.

For example, to set up a workspace in one tab:

1. Open a New Tab, double-click it and name it *My project*.
2. Right-click it and choose **Split Horizontally**.
3. *My project* now holds two New Tabs side by side. Switch to another tab in the same group and the
   split goes out of view with it; switch back and it returns.

This is how one tab bar ends up holding several complete workspaces (see [A tab can hold a
layout](window-composition.md#a-tab-can-hold-a-layout)). A tab you’ve named keeps its name when it’s
split. One without a name is labeled *Group*, and its old label moves inside with its content.

While you point at a split command, Deepscape outlines the area it divides. Splitting is offered on a
tab that holds a single page, terminal or app. A tab that already holds a layout is split further from
the groups inside it.

## Working with a split

A split has a menu of its own, for changing the split as a whole. Open it in one of these ways:

- right-click the divider between two panes,
- choose **Current split** on the group menu or the window menu,
- right-click the split in **Layout → Show Tree**.

| Command | What it does |
|---|---|
| **Add Column Before** / **After**, or **Add Row Before** / **After** | Adds a pane with a New Tab next to this group. All panes in the split make room for it |
| **Swap Panes** | Swaps two neighboring panes. Each keeps its size |
| **Make Panes Equal** | Gives all panes in the split the same size |
| **Wrap in Group** | Puts the whole split inside a tab of a new group, so you can add tabs beside it |

On a divider, the command is **Add Column** or **Add Row**, and the pane opens between the two
panes. In **Show Tree**, it opens at the end of the split.

For example, to get three equal columns, split a group horizontally, then right-click the divider and
choose **Add Column**.

A pane between two others has two swap commands, such as **Swap with Left Pane** and **Swap with Right
Pane**. While you point at a command, Deepscape outlines the panes it affects and shows where the
dividers will be.

When splits are nested, **Current split** is the innermost one around the group. To change an outer
split, right-click its divider or use **Show Tree**.

## Wrapping and unwrapping

Wrapping adds a level of tabs around something:

- **Wrap Content in Group** on a **tab menu** gives that tab its own inner tab bar, with its current
  content as the first inner tab. You can then add more tabs inside it. This works whether the tab
  holds a single page, terminal or app, or a layout such as a split.
- **Wrap in Group** on a **group menu** puts the whole group inside a new tab of a new outer group.
  You can then add tabs next to it at the outer level.
- **Wrap in Group** on a **split’s menu** does the same with the whole split.

**Unwrap Group** removes such a level again and puts its content in its place. It’s on the group menu
and the tab menu when a group has a single tab and isn’t needed: when that tab holds a group or a split,
or when the group itself is inside another tab, which can hold the content directly.

When the group is inside another tab, that tab keeps its own name, or takes the inner tab’s if it has
none. Anywhere else, the name of the removed tab goes with it.

## Moving tabs

Drag a tab by its label:

- along its tab bar to **reorder** it,
- onto another group’s tab bar, in this or another window, to **move** it there,
- anywhere off a tab bar to **detach** it into a new window.

**Duplicate** on the tab menu opens a copy to the right of the tab. A tab holding a layout is copied
with everything inside it, and a copy of a loaded web page opens at the same address. To save a tab to a
file instead, see [Undo, Export and Copy](undo-and-layout-files.md#saving-a-layout-to-a-file).

## Resizing and closing

Drag the divider between two groups to resize them. Hold **Shift** while dragging to snap the divider
to a quarter, third, half, two thirds or three quarters of the split. **Make Panes Equal** on the
divider’s menu evens them out. Divider positions are saved with the session.

**Close Group** on the group menu closes the group with its tabs, and the other groups in the same split
take its space. From the keyboard, **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> X** closes the focused group.

## Other group menu items

The group menu also has **New Tab** (⌘T), the tab bar options (**Toolbar size**, **Toolbar
position** and **Hide toolbar** — see [Window and tab rendering
options](../look/window-and-tab-rendering.md)) and a **Current tab** submenu with the selected tab’s
menu. A group in a split also has [**Current split**](#working-with-a-split).

The window menu (right-click the window’s top edge) repeats these menus for whatever is focused, in
its **Current split**, **Current group** and **Current tab** submenus.

Next: [Undo, Export and Copy](undo-and-layout-files.md)
