---
website-description: Describe windows, tabs, layouts, and appearance in JSON files that ds opens.
---

# Configuration Files

Deepscape can be configured using JSON files that control window layout, tabs, and appearance. Each `.json` file in the `.deepscape/` directory describes one or more windows.

## Location

Place one or more `.json` files inside a `.deepscape/` directory in any project. When you run `ds` from that directory, Deepscape opens the windows of every config file.

```
my-project/
  .deepscape/
    app.json
    docs.json
  ...
```

Running `ds` in `my-project/` opens the windows described by `app.json` and `docs.json`.

You can also target a single config by name or by explicit path:

```sh
ds app                    # opens .deepscape/app.json
ds /path/to/config.json   # opens a specific file
```

## Format

The configuration file is a JSON object whose `windows` array lists its windows, back-to-front (the last one ends up on top). Each window's content is a single `scene` node (the node tree); the remaining fields configure the window itself. All window fields are optional — omit any to use the default. The session Deepscape saves between launches (`~/.deepscape/session.json`) uses the same format.

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "toolbarStyle": "large",
                "toolbarPosition": "top",
                "children": [
                    { "type": "surface", "title": "Dashboard", "kind": "browser", "initialUrl": "https://example.com" },
                    { "type": "surface", "title": "Docs", "kind": "browser", "initialUrl": "https://docs.example.com" }
                ]
            },
            "placements": [{
                "x": 100,
                "y": 100,
                "width": 1200,
                "height": 800
            }],
            "alwaysOnTop": false,
            "trafficLightsHidden": false
        }
    ]
}
```

**Window vs. scene.** A window's keys (`id`, `title`, `initialDir`, `placements`, `alwaysOnTop`, `focused`, `focusable`, `trafficLightsHidden`, `personalize`, `style`, `apps`) configure the window itself. Everything about *content* — including a tab bar's style, position, and visibility — lives on the nodes in `scene`, because a tab bar belongs to a group, not the window.

## The `scene` node

The window's content is a uniform tree of **nodes**. Every node declares a `type` and is exactly one of:

- **`surface`** — a leaf view: a browser page, an embedded terminal, a plugin app, or the blank chooser.
- **`group`** — a tab group. Its `children` are its **tabs** (each child's `title` is the tab label). Selecting a tab shows that child. A group owns its own tab bar (`toolbar*` fields).
- **`split`** — tiled panes. Its `children` are laid out side by side or stacked, separated by draggable dividers.

The tree is fully recursive: a `split`'s child or a `group`'s tab can be any node, so a tab can contain sub-tabs (a nested `group`) or a split (a `split`), to any depth. A `split`'s children should be `group` or `split` nodes; a bare `surface` becomes visible only as a `group` child (a tab).

If `scene` is omitted, the window opens empty.

### `surface` nodes

| Field           | Type     | Description            |
|-----------------|----------|------------------------|
| `title`         | string   | Tab label (used when the surface is a `group` child). Defaults to a name derived from `kind`. A `title` set here is treated as user-chosen and stays fixed unless `autoTitle` is also `true`. |
| `autoTitle`     | bool     | Whether `title` is auto-managed. When `true`, a browser tab relabels itself from its page title (falling back to the URL without its scheme). Defaults to `true` when no `title` is given, `false` when one is. |
| `kind`          | string   | `"browser"` (default), `"terminal"` (embedded terminal), `"new"` (blank chooser), or a plugin app name |
| `initialUrl`    | string   | URL or file path a browser surface loads (the seed). Set explicitly by the user; unlike `currentUrl` it is never overwritten on save. When set it always wins — the tab always reopens at this URL, and the live `currentUrl` is not saved |
| `currentUrl`    | string   | The browser tab's **live** location (browser surfaces). Written automatically when a layout/session is saved, capturing the web view's current URL (after redirects / navigation), so a session reopens where it was left. Used only when `initialUrl` is unset (and not saved when it is set). Machine-managed — not authored by hand |
| `autoOpen`      | bool     | For a browser surface with an `initialUrl`, whether the web view loads immediately on open. Defaults to `false` — the tab shows a "click to open" card with the URL, and the page loads only on click (or Enter while the pane is focused). Set `true` to load right away. The browser analogue of `autorun`. Applies only to seeded tabs: a tab with no `initialUrl` (only a live `currentUrl`, or none at all) always opens immediately |
| `command`       | string   | Command to run in the terminal (optional, defaults to user's shell) |
| `autorun`       | bool     | For a terminal surface with a `command`, whether it runs immediately on open. Defaults to `false` — the terminal shows a "click to run" card and starts the command on click (and re-shows the card after it exits). Set `true` to run right away. Ignored without a `command` |
| `initialDir` | string | Absolute directory a terminal session starts in (terminal surfaces), including the directory a manual command's "click to run" card launches into. Set explicitly by the user; unlike `currentDir` it is never overwritten on save. When set it always wins — the command always runs in this directory, and the live `currentDir` is not saved. Falls back to the project directory if omitted or if the path no longer exists |
| `currentDir` | string | Absolute directory a **restored** terminal reopens in (terminal surfaces). Written automatically when a layout/session is saved, capturing the shell's live current directory, so a session reopens where it was left. Used only when `initialDir` is unset (and not saved when it is set). Falls back to the project directory if omitted or if the path no longer exists |
| `id`            | string   | Optional stable identifier (see below) |
| `args`          | object   | Key-value string pairs passed to plugin apps as URL query parameters |
| `style`         | string   | `"light"`, `"dark"`, or omit to inherit from the tab's container (ultimately global settings). Themes the tab's content (including embedded terminals), not the tab bar around it |
| `injectScripts` | string[] | JavaScript files to inject into the page (optional, browser surfaces only) |
| `target`        | object   | The pane's name as a link target: `{ "scope": …, "name": … }`, written when a page opens a pane by name (see [Named Targets](webapi/named-targets.md)). Machine-managed |
| `targetScope`   | string   | The scope in which this pane's pages name their target panes (see [Named Targets](webapi/named-targets.md)). Machine-managed |

The `kind` field selects which renderer to use. The default is `"browser"` (WKWebView). Set it to `"terminal"` to embed a native terminal powered by [Ghostty](https://ghostty.org). Terminal surfaces don't need an `initialUrl` — they start the user's default shell in the project directory; use `command` to run a specific command instead. Any other value is treated as a **plugin app name** — see [Plugin Apps](plugin-apps.md).

The `id` field helps Deepscape track tabs across config changes. When you reorder, add, or remove tabs, surfaces with the same `id` preserve their session (scroll position, terminal history, etc.). When omitted, tabs are matched by content (URL or command). If you have multiple similar tabs, use explicit unique `id` values to ensure correct matching.

The `args` field passes key-value pairs to plugin apps as URL query parameters. Relative file paths in args values (starting with `./` or `../`) are resolved to absolute paths relative to the `.deepscape/` directory. Macros like `{{DS_PATH}}` are expanded in args values just like in URLs.

The `initialUrl` field accepts fully qualified URLs (`https://example.com`) or file paths. File paths are resolved relative to the config file's directory, not the working directory. Absolute paths (starting with `/`) are used as-is.

The `injectScripts` field lists JavaScript files to inject into the page at document start. Paths follow the same resolution rules as `initialUrl` — relative paths resolve against the config file's directory, absolute paths are used as-is, and URLs with a scheme (e.g. `https://`) are loaded as external `<script>` tags. Local files are read from disk and injected inline. Scripts run in the global scope; wrap your code in an IIFE to avoid variable collisions:

```js
(function() {
    // your code here
})();
```

### `group` nodes

| Field             | Type    | Description |
|-------------------|---------|-------------|
| `children`        | array   | The group's tabs — each an arbitrary node |
| `title`           | string  | Tab label when this group is itself a tab (a nested group) |
| `style`           | string  | `"light"`, `"dark"`, or omit to inherit — when this group is itself a tab, sets the base theme for its content and everything inside it (unless a descendant overrides its own) |
| `selected`        | number  | Optional index of the initially selected tab (default 0) |
| `active`          | boolean | Optional — marks this pane as the initially focused one. At most one group per window should set it; defaults to the first pane. Written automatically when a layout/session is saved |
| `toolbarHidden`   | boolean | Optional — hide this group's tab bar |
| `toolbarStyle`    | string  | Optional per-group `"large"` / `"compact"` / `"tiny"` |
| `toolbarPosition` | string  | Optional per-group `"top"` / `"bottom"` / `"left"` / `"right"` |
| `toolbarWidth`    | number  | Optional per-group vertical-sidebar width in points (default 200) |

The `toolbar*` fields configure this group's own tab bar. When omitted they fall back to app-wide defaults (the **Toolbar Appearance** settings; `top` position, 200 pt width). Every group — including the scene root — owns its tab bar this way; there are no window-level toolbar keys.

A group whose `children` are all surfaces is an ordinary tab strip:

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "children": [
                    { "type": "surface", "title": "Docs", "initialUrl": "../docs/guide.md" },
                    { "type": "surface", "title": "App", "initialUrl": "https://localhost:3000" },
                    { "type": "surface", "title": "Shell", "kind": "terminal" }
                ]
            }
        }
    ]
}
```

A tab can itself contain sub-tabs — make that tab a nested `group`:

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "toolbarPosition": "left",
                "children": [
                    {
                        "type": "group",
                        "title": "Workspace",
                        "children": [
                            { "type": "surface", "title": "Shell", "kind": "terminal" },
                            { "type": "surface", "title": "Logs", "kind": "terminal" }
                        ]
                    },
                    { "type": "surface", "title": "Reference", "initialUrl": "https://example.com" }
                ]
            }
        }
    ]
}
```

### `split` nodes

| Field         | Type     | Description |
|---------------|----------|-------------|
| `orientation` | string   | `"horizontal"` (children side by side, left→right) or `"vertical"` (children stacked, top→bottom) |
| `children`    | array    | The child panes (each a `group` or nested `split`) |
| `ratios`      | number[] | Optional initial size fractions per child. `orientation` decides whether they divide width (`horizontal`) or height (`vertical`). Omit for equal sizes. |
| `title`       | string   | Tab label when this split is itself a tab (a split inside a group) |
| `style`       | string   | `"light"`, `"dark"`, or omit to inherit — when this split is itself a tab, sets the base theme for everything inside it (unless a descendant overrides its own) |

`horizontal` places children **side by side**; `vertical` **stacks** them:

```
"orientation": "horizontal"      "orientation": "vertical"
┌────────┬────────┐              ┌─────────────────┐
│        │        │              │        A        │
│   A    │   B    │              ├─────────────────┤
│        │        │              │        B        │
└────────┴────────┘              └─────────────────┘
```

Example — a terminal group beside a nested split (a web view above another terminal):

```json
{
    "windows": [
        {
            "scene": {
                "type": "split",
                "orientation": "horizontal",
                "ratios": [0.5, 0.5],
                "children": [
                    {
                        "type": "group",
                        "children": [
                            { "type": "surface", "title": "Shell", "kind": "terminal" },
                            { "type": "surface", "title": "Docs", "kind": "preview", "args": { "file": "../README.md" } }
                        ]
                    },
                    {
                        "type": "split",
                        "orientation": "vertical",
                        "children": [
                            { "type": "group", "children": [ { "type": "surface", "title": "App", "initialUrl": "http://localhost:3000" } ] },
                            { "type": "group", "children": [ { "type": "surface", "title": "Term", "kind": "terminal" } ] }
                        ]
                    }
                ]
            }
        }
    ]
}
```

Every surface kind works in any pane. Dividers can be dragged to resize (this is not saved back to the config). Panes can also be created and closed interactively, and keyboard navigation treats every pane like an independent window — see [User Interface](user-interface.md#split-panes) and [Keyboard Shortcuts](keyboard-shortcuts.md).

## `apps`

An optional object that overrides plugin app resolution for this window. Each key is an app name, and the value is an object with a `url` field pointing to an externally-running app instance. This is useful for developing plugin apps — you can run the app manually with a debugger and point Deepscape at it.

```json
{
    "windows": [
        {
            "apps": {
                "preview": { "url": "http://localhost:9100/devtoken1" }
            },
            "scene": {
                "type": "group",
                "children": [
                    { "type": "surface", "title": "README", "kind": "preview", "args": { "file": "../README.md" } }
                ]
            }
        }
    ]
}
```

When an app has an entry in `apps`, Deepscape skips process management and uses this URL as the base for all tabs of that app type. The URL must include the security token as a path segment.

## `id`

Type: `string` (a UUID). Default: absent.

The window's identity. When you open a config, a window whose `id` matches an open window updates that window in place — its content, flags and placements — instead of opening another. A window without an `id` opens as a new window every time its config is opened, so give each window an `id` (for example from `uuidgen`) when you plan to edit the config and re-open it. `ds close` closes the open windows whose ids appear in the config.

## `title`

Type: `string`. Default: the config's file name without `.json`.

The window's title, shown in the Window menu and Mission Control.

## `initialDir`

Type: `string`. Default: the project the config belongs to (the parent of `.deepscape/`).

The window's starting directory — the window-level counterpart of a terminal surface's `initialDir`. Terminals without their own `initialDir` start in it, it provides the `DS_PATH` / `DS_PORT_BASE` environment variables and `{{DS_…}}` macros, and plugin apps run per project. A relative path resolves against the config file's directory. The session keeps it, so a restored window stays tied to its project.

## `placements`

Where the window goes, as a list with one entry per display, most preferred first. When the window opens, the first entry whose display is connected is used; if none is, the first entry applies on the display you last used.

| Field     | Type               | Description                          |
|-----------|--------------------|--------------------------------------|
| `display` | string             | The display's UUID (see `ds list displays`). Omit to apply the entry to whichever display the window opens on |
| `desktop` | string             | The UUID of a desktop (Space) on that display (see `ds list desktops`). The window opens there without switching you to it. Omit, or name a desktop that no longer exists, to use the display's current desktop |
| `x`       | number \| string   | X position of the window (relative to usable screen width) |
| `y`       | number \| string   | Y position of the window (relative to usable screen height, from the top) |
| `width`   | number \| string   | Window width (relative to usable screen width) |
| `height`  | number \| string   | Window height (relative to usable screen height) |

All fields are optional — omitted values fall back to the default window geometry (Settings → Default Window Geometry). Omitting `placements` altogether uses that default too.

Each dimension value can be specified in three formats:

- **Number** — absolute points (e.g. `1200`)
- **Percentage string** — percentage of the usable screen dimension (e.g. `"50%"`)
- **Fraction string** — fraction of the usable screen dimension (e.g. `"1/3"`)

Deepscape itself always writes percentages (with up to three decimal places), so a saved position scales with the display's resolution.

```json
{
    "windows": [
        {
            "placements": [{
                "x": 0,
                "y": 0,
                "width": "50%",
                "height": "100%"
            }]
        }
    ]
}
```

A window that should sit on an external display when it's connected, and on the built-in display otherwise:

```json
{
    "windows": [
        {
            "placements": [
                { "display": "37D8832A-2D66-02CA-B9F7-8F30A301B230", "x": "50%", "y": 0, "width": "50%", "height": "100%" },
                { "x": 0, "y": 0, "width": "100%", "height": "100%" }
            ]
        }
    ]
}
```

The coordinate system uses a **top-left origin**: `x: 0, y: 0` places the window at the top-left corner of the usable screen area (below the menu bar), with Y increasing downward. Percentage and fraction values are relative to the usable screen area, which excludes the menu bar and Dock.

> **Note:** The final window frame is affected by the global **Window Inset** setting (Settings → Window Inset). Each window is shrunk by this many points on all sides, creating gaps between adjacent tiled windows. The default is 1 pt; set to 0 for flush tiling.

### Multiple displays

Deepscape remembers where each window sits on every display it has been on, the way macOS does for ordinary apps. Moving or resizing a window — including dragging it to another display — records its position for that display and makes that display the window's first choice. When a display is disconnected, its windows move to a remaining display; when it's reconnected, they return to where they were on it. A window you move while its display is away stays where you put it.

Each remembered position also records which desktop (Space) of that display the window was on, so after a restart windows return to their desktops — including ones you aren't looking at — without switching you to them. Desktop UUIDs survive restarts, but deleting a desktop retires its UUID: a window whose desktop is gone opens on the display's current desktop.

These remembered positions are saved in the session, not written back to the config file: opening the config again places its windows by the config's own `placements`.

## `alwaysOnTop`

Type: `boolean`. Default: `false`.

Keep the window floating above all other windows.

## `focusable`

Type: `boolean`. Default: `true`.

Whether this window participates in keyboard navigation. When set to `false`, the window is excluded from arrow-key spatial navigation, `[` / `]` sequential cycling, and `\` toggle-to-previous. Useful for status banners or always-on-top overlays that should not interrupt the navigation flow.

## Toolbar chrome (`toolbarStyle` / `toolbarPosition` / `toolbarWidth` / `toolbarHidden`)

A tab bar belongs to a **group**, not the window, so these live on `group` nodes in `scene` — see [`group` nodes](#group-nodes). Set them on the scene root group to control the window's primary tab bar; set them on a nested group to control that pane's strip.

- **`toolbarStyle`** — `"large"` (default), `"compact"`, or `"tiny"`. Controls tab-button size only; for a vertical (`left`/`right`) menu it does **not** change the sidebar width.
- **`toolbarPosition`** — `"top"` (default), `"bottom"`, `"left"`, or `"right"`. `left`/`right` render a vertical sidebar; a left sidebar insets its tabs below the traffic lights when visible.
- **`toolbarWidth`** — width in points of a vertical sidebar (default 200); ignored for `top`/`bottom`. Draggable at runtime; the drag isn't written back to the config.
- **`toolbarHidden`** — hide this group's tab bar. Only takes effect while the group holds a single tab; a group with two or more tabs always shows its bar so its tabs stay reachable, and adding a second tab to a hidden group reveals the bar. When the scene root group is hidden, you can still drag the window by the strip along its top edge, and right-clicking it opens a context menu for tab switching and settings.

When omitted, each falls back to the app-wide defaults (the **Toolbar Appearance** settings; `top` position, 200 pt width).

## `trafficLightsHidden`

Type: `boolean`. Default: `false`.

Hide the window traffic light buttons (close, minimize, zoom). This is an independent window property — it is not coupled to any group's `toolbarHidden`. For a fully chrome-less window (e.g. a banner), set both `"trafficLightsHidden": true` and the scene group's `"toolbarHidden": true`.

## `personalize`

Type: `object`. Default: absent (no personalization).

Personalizes the chrome around the window's top-level toolbars. It holds two independent,
optional parts:

- **`background`** — a fill drawn behind the toolbars, running from the toolbar edge and
  bleeding slightly past the strip toward the content.
- **`tabBar`** — per-color overrides for the top-level tab bar.

```json
"personalize": {
    "background": { "image": "media/toolbar-bg.png" },
    "tabBar": { "activeButtonBackground": "#3b82f6ff", "activeButtonText": "#ffffffff" }
}
```

> **Legacy shape.** A `personalize` that holds a bare `solid`, `gradient`, or `image` (the
> pre-`tabBar` format) is still accepted and read as the `background`.

### `background`

Exactly one of `solid`, `gradient`, `image`, or `wallpaper`; the key that is present selects
the kind.

**Solid** — a single flat color, given as `#RRGGBB` (opaque) or `#RRGGBBAA` (with alpha):

```json
"personalize": { "background": { "solid": "#3b82f6cc" } }
```

**Gradient** — two colors rendered as a gradient. Both are optional:

```json
"personalize": {
    "background": { "gradient": { "start": "#3b82f680", "end": "#8b5cf600" } }
}
```

- **`start`** — the color nearest the toolbar edge.
- **`end`** — the color nearest the content.

A missing color reads as the theme background at full transparency, so a single gradient
color fades into nothing.

**Image** — an external image, stretched to fill the area (cover-fit: scaled to cover,
cropped to fit):

```json
"personalize": { "background": { "image": "media/toolbar-bg.png" } }
```

The path may be absolute (a leading `/` or `~`) or relative to the config file's
directory. Relative paths only resolve when the config is loaded from a file — for a
project config that is the `.deepscape/` directory; for the restored session it is
`~/.deepscape/`.

**Wallpaper** — a plugin app that can run as a wallpaper (its manifest declares
`wallpaperMode`; see [Plugin Apps](plugin-apps.md#running-as-a-wallpaper)), filling the area
like an image does. `app` names the app and `args` holds its settings, the same arguments its
tabs take:

```json
"personalize": {
    "background": { "wallpaper": { "app": "live-wallpapers", "args": { "auto": "true" } } }
}
```

The wallpaper takes no clicks: the tab bar above it keeps them. Each top-level pane of the
window runs its own copy of the app, all with the same settings.

When the fill resolves to nothing (a transparent solid, an empty gradient, a missing image,
or no wallpaper app), no background is drawn.

### `tabBar`

Color overrides for the window's top-level tab bar (nested split-pane strips keep the
theme defaults). Each key is optional and given as `#RRGGBB` or `#RRGGBBAA`; an omitted key
keeps the theme default, so a present key is an explicit override.

```json
"personalize": {
    "tabBar": {
        "background": "#00000033",
        "inactiveButtonBackground": "#ffffff14",
        "inactiveButtonText": "#ffffffb3",
        "activeButtonBackground": "#3b82f6ff",
        "activeButtonText": "#ffffffff"
    }
}
```

- **`background`** — the area behind all the tab buttons (replaces the default darkening
  wash).
- **`inactiveButtonBackground`** — a rest fill behind each non-selected tab (there is none
  by default).
- **`inactiveButtonText`** — the label color of non-selected tabs.
- **`activeButtonBackground`** — the selected tab's pill fill.
- **`activeButtonText`** — the selected tab's label color.

### Editing at runtime

Edit personalization from the toolbar context menu (**Personalize…**), which offers a
None / Solid / Gradient / Image / Wallpaper picker for the background with a live preview,
and a checkbox + color well for each tab bar color. **Wallpaper** lists the installed apps
that can run as a wallpaper, with the chosen app's settings below it. An unchecked tab bar
color falls back to the default and is not written; **None** clears the background.

## Macro Expansion in URLs

Surface URLs support macros that Deepscape expands before loading. This is useful when multiple windows in the same project need to agree on ports or identity. For example, a terminal surface can start a dev server on a port derived from `DS_PORT_BASE`, while a browser surface loads that same URL using `{{DS_PORT_BASE}}` — both resolve to the same value, so they stay in sync. When multiple projects are open simultaneously, each gets its own port range, avoiding collisions. The folder ID can also be used to construct unique localhost names (e.g. `a1b2c3d4.localhost`), which keeps local storage and cookies isolated between projects.

Embedded terminal surfaces (`"kind": "terminal"`) receive the same values as environment variables (`DS_FOLDER_ID`, `DS_PORT_BASE`, `DS_PATH`) automatically — no macros or extra configuration needed. See [Terminal Windows](terminal-emulator-windows.md#environment-variables) for details.

| Macro              | Description                                      |
|--------------------|--------------------------------------------------|
| `{{DS_FOLDER_ID}}` | Stable 8-character identifier derived from the project folder path |
| `{{DS_PORT_BASE}}` | Base port number assigned to the project (starts at 5180, increments by 10 per folder) |
| `{{DS_PATH}}` | Full path to the project folder |
| `{{DS_PATH_URLENCODED}}` | URL-encoded project folder path |

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "children": [
                    { "type": "surface", "title": "App", "initialUrl": "http://{{DS_FOLDER_ID}}.localhost:{{DS_PORT_BASE}}" }
                ]
            }
        }
    ]
}
```

After expansion, the URL might become:

```
http://a1b2c3d4.localhost:5180
```

The folder ID is a SHA256-based hash of the project path, so it stays the same across app restarts for a given folder. Port bases are assigned at runtime in the order folders are opened.

## Terminal Configuration

Embedded terminal surfaces (`"kind": "terminal"`) are powered by [Ghostty](https://ghostty.org). Their appearance — colors, font, cursor style, etc. — is driven by Deepscape's own settings (colors, terminal style, padding, and the monospace font with the **Typography: Terminal** size, weight and line height), which Deepscape renders into a light and a dark Ghostty configuration in memory. There are no Ghostty config files on disk.

The terminal uses the first family in the monospace font setting; if that font isn't installed, or the setting names only a generic family such as `monospace`, it falls back to Ghostty's built-in JetBrains Mono. The font weight applies only to variable fonts (such as JetBrains Mono installed from its variable `[wght]` files) — other fonts and the built-in fallback draw at their regular weight.

The global terminal style is always light or dark, so the app-level default is simply whichever of the two matches it.

Deepscape re-renders both from its settings on launch and whenever settings change, using [Ghostty's configuration syntax](https://ghostty.org/docs/config) — a simple `key = value` format:

```
background = #1e1e1e
foreground = #e6e1dc
font-family = "JetBrains Mono"
cursor-color = #ffffff
```

**Per-tab theme.** Each terminal surface is themed individually: a tab set to render light gets the light variant, one set to dark gets the dark variant, so a light terminal and a dark terminal can sit side by side in the same window. A tab with no explicit style follows the theme it inherits from its container (ultimately the global terminal style). Changes apply live — no restart needed.

These are the *only* Ghostty configs Deepscape loads — it deliberately ignores any standalone Ghostty install's config (`~/.config/ghostty/config` or `~/Library/Application Support/com.mitchellh.ghostty/config`), so embedded terminals look the same on every machine regardless of what else is installed. Change the terminal colors/font in Deepscape's settings. Older versions wrote `~/.deepscape/ghostty-light.conf` and `ghostty-dark.conf`; those files are no longer read and can be deleted.

## Applying Changes

Config files aren't watched. After editing a config, run `ds open` again (`ds`, `ds app` or `ds path.json`): windows whose `id` matches an open window update in place, and the rest open as new windows. Windows that aren't in the config are left alone — use `ds close` to close a config's windows.

## Example

A monitoring dashboard that stays on top with a compact toolbar:

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "toolbarStyle": "compact",
                "children": [
                    { "type": "surface", "title": "Grafana", "initialUrl": "https://grafana.internal:3000" },
                    { "type": "surface", "title": "Logs", "initialUrl": "https://kibana.internal:5601" }
                ]
            },
            "placements": [{
                "width": 900,
                "height": 600
            }],
            "alwaysOnTop": true
        }
    ]
}
```
