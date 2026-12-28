# Named Targets

A link or `window.open()` call that names its target — `<a target="name">`,
`window.open(url, "name")` — loads into the pane that carries that name. The first open
creates the pane; later opens under the same name navigate it. This is how a page drives
other panes, such as a list in one pane opening each item's detail in another, including
pages a page can't embed in an `<iframe>`.

Deepscape's named panes go further than a browser's named windows:

- **They're saved.** A pane keeps its name in the session, so after a relaunch the page's
  links still reach it.
- **They can move.** Drag the pane to another tab bar, window or display, and opens under its
  name still find it.
- **They can be split panes and windows**, not only tabs (see [Placement](#placement)).

## Scope

A name belongs to the pane that opened it. Two unrelated pages that both use the same
name each get their own pane, and neither can navigate the other's. A pane opened by name
shares its opener's names, so a detail pane can open into a pane its opener created.

Copying a layout — **Duplicate**, pasting or importing a layout — gives the copy names of
its own. A copied opener drives the copied panes, never the originals, and a pane copied
without its opener is an ordinary tab.

To release a pane from its opener, right-click its tab and choose **Unlink from Opener**.
The opener's next open under that name creates a new pane.

## Which pages can use it

| Page | `<a target="name">` | `window.open(url, "name", features)` | Placement features | Pane URLs |
|------|---|---|---|---|
| Plugin app pages, `deepscape://` pages, local `file:` pages | Yes | Yes | Yes | Web pages, local files, plugin apps |
| Any other website | Yes | No — WebKit's popup | No — always a tab | Web pages |

A website's `window.open()` stays a regular popup because sites depend on what it returns:
sign-in and payment popups report back through `window.opener`, and other pages script the
window they opened. A named pane is a separate page, so `window.open` returns `null` for it.

A name the page resolves itself is left to the page: the reserved names (`_blank`,
`_self`, `_parent`, `_top`) and the names of the page's own frames. A click with a modifier
key, or with the middle button, opens an ordinary new tab as usual. A link to another app's
URL scheme (such as `mailto:`) is handled as usual too.

Only the page's main frame can open named panes; an embedded frame can't.

## Placement

The features string of `window.open` says where a pane goes when it doesn't exist yet. It's
a comma-separated list:

| Feature | Meaning |
|---------|---------|
| `x-deepscape-tab` | A new tab beside the opener. The default. |
| `x-deepscape-split=right`, `=left`, `=above`, `=below` | A new pane beside the opener. It splits the opener's group, or the opener's tab when that tab has siblings or a name the user gave it. In a split of the same direction, the pane joins it with an equal share. |
| `x-deepscape-window` | A new window. |
| `x-deepscape-of=name` | Place the new pane beside the pane named `name` instead of the opener. |
| `x-deepscape-focus` | Give the pane keyboard focus and make its window the active one, whether the pane is new or not. |

```js
window.open(url, "detail", "x-deepscape-split=right");
window.open(url, "source", "x-deepscape-split=below,x-deepscape-of=detail");
```

When the opener's tab has neighbors in its tab bar, or a name the user gave it, the split goes
inside that tab: its content takes one side and the new pane the other, and the neighbors stay
as they are. Otherwise the new pane opens beside the opener's group. When the opener already is
one of the panes of a split in the same direction, the new pane joins that split beside it with
an equal share, so a page can lay out several even panes in a row.

`x-deepscape-of` names a pane the same way the target does, among the opener's names. The
new pane goes where that pane is: split beside it the same way, or a new tab in its tab
bar — in its window, even when that isn't the opener's. When no pane has that name, the new
pane goes beside the opener instead. `x-deepscape-window` ignores it.

A plain `<a target="name">` link creates its pane as a tab. To place it, keep the link — so
it still shows its address on hover and opens a new tab on ⌘-click — and open it from a
click handler:

```js
link.addEventListener("click", (event) => {
  event.preventDefault();
  window.open(link.href, link.target, "x-deepscape-split=right");
});
```

Deepscape's features carry the `x-deepscape-` prefix, so they can't clash with the standard
`window.open` features. Features without it, such as a popup's `width` and `height`, are
ignored.

An existing pane is brought into view either way: its tab is selected and its window comes
to the front. Without `x-deepscape-focus`, keyboard focus stays in the opener, so a page
driven from the keyboard keeps working.

## What a pane shows

A web or `file:` URL shows the page. A `deepscape://app/<name>/?<args>` URL shows the
[plugin app](plugin-apps.md) `<name>` with those args. Opening a URL of the other kind
into an existing pane switches the pane over, keeping its name.

Loading into an existing page is a normal navigation, so the pane's Back button returns to
the previous page. A pane showing an app gets the new args as its `args` event (see
[Applying new arguments](plugin-apps.md#applying-new-arguments)). A pane that is
suspended, or that hasn't opened its page yet, opens the new one right away.

## In a configuration file

The name is saved on the pane as `target`, and the opener's scope as `targetScope` (see
[Configuration Files](../user/technical/config-file-format.md#surface-fields)). Deepscape writes both;
you don't need to author them.

Next: [App-Owned Surfaces](owned-surfaces.md)
