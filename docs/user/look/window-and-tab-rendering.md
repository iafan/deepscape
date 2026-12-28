# Window and Tab Rendering Options

This page goes through the parts of a Deepscape window from the outside in — the top edge, the
window buttons, the tab bars, the panes — and the options for each.

## The top edge

Deepscape windows have no title bar. Instead, a thin strip along the top edge of every window does
a title bar’s jobs:

- **Drag** it to move the window.
- **Double-click** it to make the window fill its display, and again to restore its size. Dragging a
  filled window away also restores its size.
- **Right-click** it for the window menu.

Because the strip is easy to miss, a colored line lights up along it when the pointer comes near.
**Settings → Window Appearance → Top edge glow** chooses how:

- **Proximity-based** (the default) — the line fades in as the pointer approaches the edge,
- **Simple** — the line appears at full strength when the pointer is over the strip,
- **None** — no line.

## Window buttons

The close, minimize and zoom buttons (the “traffic lights”) can be hidden with **Hide traffic
lights** on the window menu. **Show traffic lights** brings them back.

## Tab bars

Each group has its own tab bar (see [Window composition](../layouts/window-composition.md)), and
each tab bar is set up on its own from the group menu — right-click an empty spot on it:

- **Toolbar size** — **Large**, **Compact** or **Tiny**.
- **Toolbar position** — **Top**, **Bottom**, **Left** or **Right**. Left and right show the tabs
  as a vertical sidebar; drag the sidebar’s edge to change its width.
- **Hide toolbar** — hides the tab bar of a group whose single tab is a page, terminal or app. A group
  with two or more tabs always shows its tab bar, and adding a second tab to a group with a hidden tab
  bar shows it again. A group that only wraps other content has [**Unwrap
  Group**](../layouts/changing-layout.md#wrapping-and-unwrapping) instead.

New windows start with the size set in **Settings → Toolbar Appearance → Default style**.

With both the tab bar and the window buttons hidden, a window shows only its content — useful for a
video or a status display. You can still switch tabs: the window menu (right-click the top edge)
lists the window’s tabs at the top while its tab bar is hidden.

**Settings → Toolbar Appearance** also has these options, all on by default. A pinned tab is one
with a starting URL or command (see
[Pinned Tabs with Pre-configured URLs](../browser/pinned-tabs.md) and
[Pinned Tabs with Pre-configured Commands](../terminal/pinned-tabs.md)).

| Setting | When on |
|---|---|
| Dim tabs on inactive windows | Windows that aren’t focused draw their tab bar fainter |
| Highlight active tab in focused window | The selected tab in the focused window is drawn in a color instead of plain white |
| Animate tab selection | The highlight slides from the old tab to the new one |
| Animate highlighted tabs | A tab asking for attention — after a notification, for example — has a light sweep along its outline every few seconds |
| Always show close buttons | Every tab that isn’t pinned shows its close button (×), so you can see which tabs can be closed; when off, the × appears only on hover or on the selected tab |
| Tint tabs that aren’t pinned | The title and close button (×) of every tab that isn’t pinned are drawn in a color halfway between their usual color and the selection color; the selected tab keeps its usual color, since its highlight already sets it apart |

**Settings → Toolbar Appearance → Highlight recently used tabs** (off by default) helps you find
your way back to the tabs you’re working in. Each tab you’ve used in the last hour shows a small
faint circle after its title, partly traced in a solid line that shows the tab’s share of the time
spent across its tab bar: a tab that had 95% of it is traced 95% of the way round, and the lines of
all the tabs in a tab bar add up to one full circle. The time spent in the tabs inside a group
counts toward the group’s tab. Time only counts while Deepscape is in front and you’re at the
computer, and the history starts afresh each time Deepscape launches.

## Panes

In a split, each group’s area is called a pane. **Settings → Split Pane Appearance** has two options,
both on by default:

- **Rounded pane corners** — rounds the corners of each pane’s content, so the panes of a split look
  like separate tiles. In full screen, the whole window gets rounded corners too.
- **Show split lines** — draws a thin line along each divider, so you can see where one pane ends
  and the next begins.

## Zoom

**View → Zoom In** (⌘=), **Zoom Out** (⌘-) and **Actual Size** (⌘0) scale the focused tab’s content.
A web page or app grows or shrinks by 10% per step; a terminal changes its font size by one point.

## Browser tabs

A browser tab has two more display options — the address bar and link previews. They’re described
in [Working in a browser](../browser/README.md).

Next: [Common Keyboard Shortcuts](keyboard-shortcuts.md)
