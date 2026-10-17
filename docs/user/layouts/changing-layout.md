# Changing the Layout

Every layout starts as a window with one group. You build it up from there by splitting groups,
nesting layouts inside tabs, and moving tabs where you want them. Each of these is a menu command,
and the menu you use decides what it acts on:

- the **group menu** (right-click an empty spot on a tab bar) acts on the whole group,
- the **tab menu** (right-click a tab) acts on that one tab.

[Window composition](window-composition.md) explains what groups, tabs and splits are.

## Splitting a group

Suppose a window shows a browser group, and you want a terminal beside it:

1. Right-click an empty spot on the tab bar and choose **Split Horizontally**.
2. The group keeps the left half. A new group with a New Tab opens on the right and takes focus.
3. Press **T** to make it a terminal.

**Split Vertically** does the same with the new group below.

The new group copies the original’s tab bar size and visibility. Splitting a group again in the
same direction adds another group beside it in the same row (or column), so repeated splits give
equal-width columns instead of ever-smaller halves.

## Splitting inside a tab

The tab menu has the same split commands, but they split the **tab’s content** instead of the group:

1. Right-click a tab showing a web page and choose **Split Horizontally**.
2. The page moves into the left half of the tab. A New Tab opens on the right.
3. The tab now holds that whole split. Switch to another tab in the same group and the split goes
   out of view with it; switch back and it returns.

This is how one tab bar ends up holding several complete workspaces (see [A tab can hold a
layout](window-composition.md#a-tab-can-hold-a-layout)).

From the keyboard, **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> \\** splits the focused tab side by side and **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> -** stacks it
(<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> is the leader key, ⌥ Esc by default).

Splitting is offered on a tab that holds a single page, terminal or app. A tab that already holds
a layout is split further from the groups inside it.

## Wrapping and unwrapping

Wrapping adds a level of tabs around something:

- **Wrap in Group** on a **tab menu** gives that tab its own inner tab bar, with its current content
  as the first inner tab. You can then add more tabs inside it. This works whether the tab holds a
  single page, terminal or app, or a layout such as a split.
- **Wrap in Group** on a **group menu** puts the whole group inside a new tab of a new outer group.
  You can then add tabs next to it at the outer level.

**Unwrap Group** removes such a level again. It appears on the tab menu when a group holds a single
tab whose content is itself a group or a split, and puts that content in the group’s place.

## Moving tabs

Drag a tab by its label:

- along its tab bar to **reorder** it,
- onto another group’s tab bar, in this or another window, to **move** it there,
- anywhere off a tab bar to **detach** it into a new window.

**Duplicate** on the tab menu opens a copy to the right of the tab. A tab holding a layout is copied
with everything inside it, and a copy of a loaded web page opens at the same address.

## Resizing and closing

Drag the divider between two groups to resize them. Hold **Shift** while dragging to snap the divider
to a quarter, third, half, two thirds or three quarters of the split. Divider positions are saved
with the session.

**Close Group** on the group menu closes the group with its tabs, and the groups beside it take its
space. From the keyboard, **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> X** closes the focused group.

## Other group menu items

The group menu also has **New Tab** (⌘T), the tab bar options (**Toolbar size**, **Toolbar
position** and **Hide toolbar** — see [Window and tab rendering
options](../look/window-and-tab-rendering.md)) and a **Current tab** submenu with the selected tab’s
menu.

The window menu (right-click the window’s top edge) repeats both menus for whatever is focused, in
its **Current group** and **Current tab** submenus.

Next: [Undo, Export and Copy](undo-and-layout-files.md)
