---
name: deepscape
description: Configure Deepscape workspaces — create and edit .deepscape/*.json config files to open tiled browser windows, terminal shells, split panes, inline HTML banners, and inject scripts. Use this skill when the user asks to set up, modify, or manage their Deepscape workspace. Proactively suggest initializing a workspace when a project has no .deepscape/ directory yet, and periodically evaluate existing workspaces to suggest improvements — such as adding terminal windows, live-preview tabs for web projects, documentation views, or other project-relevant UI to streamline the user's workflow.
---

# Deepscape Skill Guide

## What is Deepscape

Deepscape is a macOS app that combines a browser and a terminal shell into a composable development environment. It is built for focused, intentional, decluttered activity — whether work or entertainment. The entire workspace is controlled through JSON config files: each `.json` file in a project's `.deepscape/` directory describes one or more windows, and `ds open` applies it — re-running it after an edit updates the windows in place.

## Setting Up a Workspace

A workspace is a set of `.json` files in the `.deepscape/` directory of any project:

```
my-project/
  .deepscape/
    main.json       <- opens window 1
    terminal.json   <- opens window 2
    banner.json     <- opens window 3
  src/
  ...
```

Run `ds open` from the project directory to open all windows at once, or `ds open main` to open a single config by name. (`ds` with no arguments only prints help.) `ds open <file>` or `ds open <url>` opens a file (such as a PDF) or link as a tab in the front window. A missing config or file makes `ds` print an error and exit with status 1.

## Config Schema

A config file holds a `windows` array, back-to-front (the last window ends up on top). Each window's content is a single `scene` node (the node tree); the other fields configure the window. All window fields are optional — omit any to use the default, but give every window an `id` (see below).

```json
{
    "windows": [
        {
            "id": "6F1C2E4A-8B3D-4E5F-9A1B-2C3D4E5F6A7B",
            "scene": {
                "type": "group",
                "toolbarStyle": "large",
                "toolbarPosition": "top",
                "children": [
                    {
                        "type": "surface",
                        "title": "Tab Name",
                        "id": "my-tab",
                        "initialUrl": "https://example.com",
                        "style": "dark",
                        "injectScripts": ["script.js"]
                    }
                ]
            },
            "placements": [{
                "x": "25%",
                "y": "25%",
                "width": "50%",
                "height": "50%"
            }],
            "alwaysOnTop": false,
            "focused": false,
            "trafficLightsHidden": false
        }
    ]
}
```

**Window vs. scene.** A window's keys (`id`, `title`, `initialDir`, `placements`, `alwaysOnTop`, `focused`, `focusable`, `trafficLightsHidden`, `personalize`, `style`, `apps`) configure the window. Everything about content — including a tab bar's style, position, and visibility — lives on nodes in `scene`, since a tab bar belongs to a group, not the window.

## The Node Tree

`scene` is a uniform tree of **nodes**. Every node declares a `type`, one of:

- **`surface`** — a leaf view (browser page, terminal, plugin app, or blank tab type selector).
- **`group`** — a tab group; its `children` are the tabs (each child's `title` is the tab label).
- **`split`** — tiled panes; its `children` are laid out side by side or stacked with draggable dividers.

The tree is recursive: a `group`'s tab can be any node, so a tab can contain sub-tabs (a nested `group`) or a split, to any depth. A `split`'s pane, and the `scene` itself, must be a `group` or a `split`: a `surface` needs a `group` around it to have a tab, and a config without one is refused with an error. A common window is a single `group` of surfaces.

### `surface` nodes

- `title` — tab label (used when the surface is a `group` child). Defaults to a name derived from `kind`. A `title` you set here is treated as user-chosen: it stays fixed. Omit it (or set `autoTitle`) to let a browser tab label itself from the page.
- `autoTitle` — whether `title` is auto-managed. When `true`, a browser tab relabels itself as its page title changes (falling back to the URL without its scheme). Defaults to `true` when no `title` is given and `false` when one is — so an explicit `title` is sticky unless you also set `autoTitle: true`. Clearing a tab's title in the Edit dialog turns this back on.
- `kind` — `"browser"` (default), `"terminal"`, `"new"` (blank tab type selector), or a plugin app name (e.g. `"preview"`).
- `id` — optional stable identifier; surfaces with the same `id` preserve their session across config changes.
- `initialUrl` — a web URL, a file path (relative to the config file's folder, `.deepscape/`), or a `data:text/html` URI for inline HTML (browser surfaces). The seed set by the user; never overwritten on save. When set it always wins — the tab always reopens at this URL, and the live `currentUrl` is not saved.
- `currentUrl` — a browser tab's live location, written automatically on save so a session reopens where it was left (after redirects / navigation). Used only when `initialUrl` is unset (and not saved when it is set). Machine-managed — you don't author this.
- `autoOpen` — for a browser surface with an `initialUrl`, whether the web view loads immediately on open. Defaults to `false`: the tab shows a "click to open" card with the URL, and the page loads only on click (or Enter while the pane is focused). Set to `true` to load right away. The browser analogue of `autorun`. Applies only to seeded tabs — a tab with no `initialUrl` always opens immediately.
- `command` — command to run in a terminal surface (defaults to the user's shell).
- `initialDir` — directory a new terminal session starts in (terminal surfaces), including where a manual command's "click to run" card launches. A relative path resolves against the config file's folder (`.deepscape/`), and `~` is your home folder. Set by the user and never overwritten on save; falls back to the project directory. When set it always wins — the command always runs in this directory, and the live `currentDir` is not saved.
- `autorun` — for a terminal surface with a `command`, whether it runs immediately on open. Defaults to `false`: the terminal shows a "click to run" card with the command; clicking it (or pressing Enter while the pane is focused) starts the command (and the card reappears after it exits). Set to `true` to run right away. No effect without a `command`.
- `zoom` — the content's zoom factor (browser, terminal and plugin surfaces): `1` (the default, omitted) is actual size, `1.2` is 120%. A browser or plugin page uses it as its page zoom; a terminal scales its configured font size, rounded to whole points. Written on save from View → Zoom In / Zoom Out / Actual Size, and can be authored by hand.
- `args` — settings passed to plugin apps as URL query parameters: strings, or plain `true`/`false` and numbers for on/off and number settings. Relative paths in values are resolved relative to `.deepscape/`.
- `sendSequence` — an array of steps to execute after a terminal surface is created. Each step is a single-key JSON object. Step types:
  - `{"text": "..."}` — send raw text to the PTY.
  - `{"press": "keyname"}` — simulate a key press and release (e.g. `"enter"`, `"tab"`, `"ctrl+c"`).
  - `{"keydown": "keyname"}` — send only the key-down event (for holding modifier keys across steps).
  - `{"keyup": "keyname"}` — send only the key-up event.
  - `{"pause": ms}` — wait the given number of milliseconds before the next step.
  Key values can be a name string or a raw macOS keycode number. Modifier prefixes: `ctrl`, `shift`, `alt`/`opt`, `cmd`/`super`, joined with `+`. Named keys: `enter`/`return`, `tab`, `space`, `backspace`, `delete`, `escape`/`esc`, arrow keys, `home`, `end`, `pageup`, `pagedown`, letters `a`-`z`, digits `0`-`9`, and `f1`-`f12`. Only applies to `"terminal"` surfaces.
- `style` — `"light"`, `"dark"`, or omit to inherit from the tab's container, then the window `style`, then global settings. Themes the tab's content (including embedded terminals), not the tab bar around it. When nothing in the chain overrides, a terminal falls back to its own default terminal theme.
- `injectScripts` — array of `.js` file paths (relative to `.deepscape/`) or URLs to inject at page load.

### `group` nodes

- `children` — the group's tabs (each an arbitrary node).
- `title` — tab label when this group is itself a tab (a nested group).
- `style` — `"light"`, `"dark"`, or omit to inherit — when this group is itself a tab, sets the base theme for its content and everything inside it (unless a descendant overrides its own).
- `selected` — optional index of the initially selected tab (default 0).
- `toolbarHidden` / `toolbarStyle` / `toolbarPosition` / `toolbarWidth` — this group's own tab bar (see Appearance below). Every group owns its tab bar; the scene root group controls the window's primary one. Omitted fields fall back to app-wide defaults.

### `split` nodes

- `orientation` — `"horizontal"` (panes side by side, left→right) or `"vertical"` (panes stacked, top→bottom).
- `ratios` — optional initial size fractions per child (divide width for `horizontal`, height for `vertical`); omit for equal sizes.
- `children` — the child panes, each a `group` or nested `split`.
- `title` — tab label when this split is itself a tab (a split inside a group).
- `style` — `"light"`, `"dark"`, or omit to inherit — when this split is itself a tab, sets the base theme for everything inside it (unless a descendant overrides its own).

### Window Geometry

Position and size use a **top-left origin** with percentages or fractions relative to the usable screen area (excludes menu bar and Dock). You can also specify absolute values in points for exact window dimensions (e.g. `1200` instead of `"50%"`).

### Tab-bar chrome (on `group` nodes)

These live on a `group` node — set them on the scene root group for the window's primary tab bar, or on a nested group for that pane. Omitted fields fall back to app-wide defaults.

- `toolbarStyle` — `"large"` (default), `"compact"`, or `"tiny"`. Controls tab-button size only (not the width of a vertical tab menu).
- `toolbarPosition` — which edge the tab menu sits on: `"top"` (default), `"bottom"`, `"left"`, or `"right"`. `"left"` / `"right"` render the tabs as a vertical sidebar.
- `toolbarWidth` — width in points of a vertical (`"left"`/`"right"`) tab sidebar. Default `200`. Also draggable at runtime via the divider between the sidebar and content. Ignored for top/bottom.
- `toolbarHidden` — hides this group's tab bar; the content fills the pane. Applies only to a single-tab group — a group with two or more tabs always shows its bar so the tabs stay reachable.

### Window properties

- `id` — the window's UUID (generate one with `uuidgen`). Re-opening a config updates the open window with the same `id` in place; a window without an `id` opens as a **new** window on every `ds open`. Always set it on windows you create, so iterating on a config doesn't pile up duplicate windows. `ds close` closes the open windows whose ids appear in the config.
- `title` — the window's title. Defaults to the config's file name.
- `initialDir` — the window's starting directory, the window-level counterpart of a terminal's `initialDir` (default cwd for terminals without their own, `DS_PATH`, per-project plugin apps). Defaults to the parent of `.deepscape/`; a relative path resolves against the config's directory.
- `placements` — where the window goes: a list of `{ "display", "desktop", "x", "y", "width", "height" }` entries, most preferred first. The first entry whose `display` (a display UUID from `ds list displays`) is connected wins; otherwise the first entry applies on the display last used. Omit `display` for an entry that applies wherever the window opens — the usual choice. `desktop` (a desktop UUID from `ds list desktops`) opens the window on that desktop of the display without switching to it; omit it to use the current desktop. `x`/`y` offset from the top-left of the usable screen area; each value is points (`1200`), a percentage (`"50%"`) or a fraction (`"1/3"`) of that area. Omitted fields use the default window geometry. Deepscape remembers where the user moves a window on each display in its session, not in the config.
- `trafficLightsHidden` — hides the close/minimize/zoom buttons. Independent of any group's `toolbarHidden`; for a fully chrome-less window set both.
- `style` — `"light"`, `"dark"`, or omit to inherit from global settings. A window-level theme override sitting above tabs in the chain (config → window → tab → nested tab): a Light/Dark choice themes everything in the window (content and terminals included) unless a tab overrides its own style. When omitted, each content type follows its own default — notably a terminal uses the default terminal theme rather than the global one. Editable at runtime via the toolbar context menu's **Style** submenu.
- `alwaysOnTop` — keeps the window floating above all others.
- `focused` — the window that becomes the key (focused) window when the config opens. Without one, the last window in the list that isn't `alwaysOnTop` does. Deepscape's own session marks the window you were working in this way, so a restart returns focus to it.
- `personalize` — personalizes the toolbar chrome, with two optional parts: `background` (a fill behind the toolbar) and `tabBar` (top-level tab bar color overrides). `background` is one of `{ "solid": "#RRGGBBAA" }`, `{ "gradient": { "start": "#RRGGBBAA", "end": "#RRGGBBAA" } }` (either color may be omitted — fades to transparent), `{ "image": "path.png" }` (cover-fit; path absolute or relative to the config dir), or `{ "wallpaper": { "app": "name", "args": { … } } }` (a plugin app whose manifest declares `wallpaperMode`, filling the area without taking clicks; `args` are its settings, as for its tabs). `tabBar` holds any of `background`, `inactiveButtonBackground`, `inactiveButtonText`, `activeButtonBackground`, `activeButtonText` (each `#RRGGBBAA`; omit a key to keep the theme default). Example: `{ "background": { "image": "bg.png" }, "tabBar": { "activeButtonBackground": "#3b82f6ff" } }`. A bare `solid`/`gradient`/`image` under `personalize` is still read as the `background` (legacy). Omit for none. Editable at runtime via the toolbar context menu's **Personalize…** item.

## Tiling Layouts

Tile the screen by giving each window its own placement — as several windows in one config, or one window per config file. The snippets below show just the placement of each window.

**Two columns:**

```
docs.json      → { "placements": [{ "x": "0%",    "y": "0%", "width": "50%", "height": "100%" }] }
dashboard.json → { "placements": [{ "x": "50%",  "y": "0%", "width": "50%", "height": "100%" }] }
```

**Three columns:**

```
code.json    → { "placements": [{ "x": "0%",     "y": "0%", "width": "33.33%", "height": "100%" }] }
preview.json → { "placements": [{ "x": "33.33%", "y": "0%", "width": "33.33%", "height": "100%" }] }
logs.json    → { "placements": [{ "x": "66.66%", "y": "0%", "width": "33.34%", "height": "100%" }] }
```

**Banner + two columns + quadrant:**

```
banner.json    → { "placements": [{ "x": "0%",   "y": "0%",    "width": "100%", "height": "2.5%" }] }
main.json      → { "placements": [{ "x": "0%",   "y": "2.5%",  "width": "50%",  "height": "97.5%" }] }
docs.json      → { "placements": [{ "x": "50%",  "y": "2.5%",  "width": "50%",  "height": "47.5%" }] }
terminal.json  → { "placements": [{ "x": "50%",  "y": "50%",   "width": "50%",  "height": "50%" }] }
```

## Split Views (Panes)

Besides tiling separate windows, a **single** window can be split into panes. Make `scene` a `split` node (or nest a `split` anywhere in the tree). Each pane is a `group` (its own tab bar and tabs) or another `split`; any surface kind can go in a pane's `group`. Splits nest freely.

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

A tab can also contain sub-tabs — make that tab a nested `group`:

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

Notes:

- A single `group` scene is just a window with one pane.
- Re-opening an edited config updates the window in place; if the **structure** is unchanged (same node types, orientations, and pane counts), panes keep their sessions (terminal scrollback, scroll position) — only structural changes rebuild.
- Users can also split/close panes and drag dividers interactively; divider positions are not written back to the config.
- Prefer a split when the panes belong to the *same* window/task and should move and focus together; prefer separate window configs (tiling) when they're independent surfaces the user may want to rearrange separately.

## Overlay Windows

Sometimes it makes sense to have a small floating window on top of everything else — for example, a YouTube video playing in the corner while you work. Use `alwaysOnTop` combined with `toolbarHidden` and `trafficLightsHidden` for a chrome-less overlay.

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "toolbarHidden": true,
                "children": [
                    {
                        "type": "surface",
                        "title": "Must Watch",
                        "initialUrl": "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
                    }
                ]
            },
            "placements": [{
                "x": "70%",
                "y": "70%",
                "width": "30%",
                "height": "30%"
            }],
            "alwaysOnTop": true,
            "trafficLightsHidden": true
        }
    ]
}
```

## Web Views

Point a surface's `initialUrl` at any web address:

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "children": [
                    { "type": "surface", "title": "GitHub", "initialUrl": "https://github.com" },
                    { "type": "surface", "title": "Docs", "initialUrl": "https://docs.example.com" },
                    { "type": "surface", "title": "Local App", "initialUrl": "http://localhost:3000" }
                ]
            }
        }
    ]
}
```

File paths work too — relative paths resolve from the config file's folder (`.deepscape/`), so `../` reaches the project root:

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "children": [
                    { "type": "surface", "title": "README", "initialUrl": "../README.md" },
                    { "type": "surface", "title": "Guide", "initialUrl": "../docs/guide.md" }
                ]
            }
        }
    ]
}
```

## Script Injection

Use the `injectScripts` surface field to inject JavaScript into any page at document start. Scripts are `.js` files placed in `.deepscape/` (or anywhere — paths resolve relative to the configuration file). URLs with a scheme are loaded as external `<script>` tags. Wrap code in an IIFE to avoid global scope collisions.

This is useful for customizing third-party pages you don't control — hiding UI elements, applying custom styles, loading fonts, or adding behavior.

Example — hide a sidebar and apply custom CSS on a dashboard:

```js
// .deepscape/customize-dashboard.js
(function() {
    const style = document.createElement('style');
    style.textContent = `
        .sidebar { display: none !important; }
        body { font-family: "Inter", system-ui; }
        .main-content { margin-left: 0 !important; }
    `;
    document.head.appendChild(style);
})();
```

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "children": [
                    {
                        "type": "surface",
                        "title": "Dashboard",
                        "initialUrl": "https://example.com/dashboard",
                        "injectScripts": ["customize-dashboard.js"]
                    }
                ]
            }
        }
    ]
}
```

## Terminal Windows

Deepscape includes a native terminal powered by [Ghostty](https://ghostty.org)'s libghostty. Set a surface's `kind` to `"terminal"` to embed a terminal — no external tools needed.

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "toolbarHidden": true,
                "children": [
                    {
                        "type": "surface",
                        "title": "Shell",
                        "kind": "terminal"
                    }
                ]
            },
            "placements": [{
                "x": "50%",
                "y": "50%",
                "width": "50%",
                "height": "50%"
            }],
            "trafficLightsHidden": true
        }
    ]
}
```

Use the `command` field to run a specific command instead of the default shell:

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "children": [
                    { "type": "surface", "title": "Server", "kind": "terminal", "command": "npm run dev" }
                ]
            }
        }
    ]
}
```

Use `sendSequence` to type text and simulate key presses after the shell starts:

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "children": [
                    {
                        "type": "surface",
                        "title": "Shell",
                        "kind": "terminal",
                        "sendSequence": [
                            {"pause": 200},
                            {"text": "echo hello"},
                            {"press": "enter"}
                        ]
                    }
                ]
            }
        }
    ]
}
```

Terminal appearance (colors, font, cursor style) is driven by Deepscape's settings, which Deepscape renders into [Ghostty's config syntax](https://ghostty.org/docs/config) in memory — there are no Ghostty config files to edit.

Each terminal session automatically receives `DS_FOLDER_ID` and `DS_PATH` as environment variables. These are the same values available as `{{…}}` macros in browser surface URLs.

For a dev server and a browser tab showing it, give the tab that holds both its own ports: put `"ownPorts": true` on a `split` or `group` node that is a child of a `group`, use `$DS_PORT_BASE` in the terminal's `command`, and `http://localhost:{{DS_PORT_BASE}}` as the browser's `initialUrl`. `DS_PORT_1` to `DS_PORT_9` are the next nine ports, for more servers. Deepscape picks free ports each time the layout is opened. The names mean nothing outside a tab with `ownPorts`, so a server and its browser must be inside the same one.

## Inline HTML in URLs

Use `data:text/html` URLs to embed HTML directly — no server needed. This is ideal for thin banners, status bars, or decorative strips.

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "toolbarHidden": true,
                "children": [
                    {
                        "type": "surface",
                        "title": "Banner",
                        "initialUrl": "data:text/html;charset=utf-8,<html><head><style>body{margin:0;background:linear-gradient(to right,rgb(74,144,217),rgb(217,74,142));display:flex;align-items:center;justify-content:center;height:100vh;font-family:system-ui}p{margin:0;color:rgba(255,255,255,0.85);font-size:min(70vh,8vw);font-weight:200;white-space:nowrap}</style></head><body><p>My Project</p></body></html>"
                    }
                ]
            },
            "placements": [{
                "x": 0,
                "y": 0,
                "width": "100%",
                "height": "2.5%"
            }],
            "trafficLightsHidden": true
        }
    ]
}
```

Key points for inline HTML:

- The entire HTML goes into the `initialUrl` field as a `data:text/html;charset=utf-8,` URI.
- Use `toolbarHidden` and `trafficLightsHidden` to remove all chrome.
- Set a small `height` (e.g. `"2.5%"`) for a banner strip.
- CSS tips: `margin:0` on body, `height:100vh` to fill the window, flexbox to center content.

### More Inline Examples

**Project title strip:**

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "toolbarHidden": true,
                "children": [
                    {
                        "type": "surface",
                        "title": "Title",
                        "initialUrl": "data:text/html;charset=utf-8,<html><body style='margin:0;background:%23222;color:%23aaa;display:flex;align-items:center;padding-left:2vw;height:100vh;font-family:system-ui;font-size:min(60vh,1.5vw);font-weight:500;letter-spacing:0.05em'>MY PROJECT</body></html>"
                    }
                ]
            },
            "placements": [{
                "x": "0%",
                "y": "0%",
                "width": "100%",
                "height": "2%"
            }],
            "trafficLightsHidden": true
        }
    ]
}
```

**Vibe counter:**

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "toolbarHidden": true,
                "children": [
                    {
                        "type": "surface",
                        "title": "Vibe",
                        "initialUrl": "data:text/html;charset=utf-8,<html><body style='margin:0;background:%23111;color:%23eee;display:flex;align-items:center;justify-content:center;height:100vh;font-family:system-ui;font-size:min(60vh,1.8vw);font-weight:200'><span id='t'></span><script>var start=new Date('2025-06-01T00:00:00');setInterval(()=>{var d=Date.now()-start;var dd=Math.floor(d/864e5);var hh=Math.floor(d%%864e5/36e5);var mm=Math.floor(d%%36e5/6e4);document.getElementById('t').textContent='Vibing for '+dd+' days '+hh+' hours '+mm+' minutes'},1000)</script></body></html>"
                    }
                ]
            },
            "placements": [{
                "x": "0%",
                "y": "0%",
                "width": "100%",
                "height": "3%"
            }],
            "trafficLightsHidden": true
        }
    ]
}
```

## Iterative Workflow

You don't need to build the entire workspace upfront. Start small and iterate. Deepscape doesn't watch config files — **after you finish editing a config, run `ds open <file.json>`** (or `ds open` for every config in `.deepscape/`) to apply it.

1. Create the `.deepscape/` folder and a config with one window that has only an `id` (e.g. `{ "windows": [{ "id": "<uuidgen output>" }] }`), then run `ds open .deepscape/<name>.json` — a blank window appears. Ask the user what they want to see in it.
2. To add windows, add entries to `windows` (each with its own `id`) or add more `.json` files, then run `ds open` on the file.
3. After editing a config, run `ds open` on it again — windows whose `id` matches update in place.
4. Removing a window from a config doesn't close it; run `ds close <file.json>` before removing it (or ask the user to close it).

This means you can build up a workspace incrementally: start with window placements, then add tabs, then tweak appearance — re-opening the config after each change applies it without restarting anything.

In some cases, the user might benefit from having their workspace change dynamically based on the nature of the work. Use your judgment to see if there are ways to optimize the workspace — for example, suggesting a relevant documentation tab or swapping in a different dashboard. But always check with the user before modifying their workspace (adding a tab, replacing a URL, etc.). Never alter the user's workspace without their explicit permission.

## Plugin Apps

Plugin apps are external executables that serve rendered content to Deepscape's WebView tabs. They enable custom file rendering, live previews, and other interactive content that isn't natively supported by a browser.

**Using a plugin app in a config:**

```json
{
    "windows": [
        {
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

The `preview` app shows any file: it renders Markdown, shows HTML as is, highlights source code, displays images and PDFs, and plays video and audio.

The `file-browser` app lists a folder. Its `root` arg sets the folder and defaults to the project folder. Folders open in place, and files open in a `preview` pane beside the list, with the same `root`, so `{ "kind": "file-browser", "args": { "root": ".." } }` gives the user a browsable view of the project.

The preview app also supports a `watch` arg for live-reloading when sibling files change. Pass comma-separated glob patterns (relative to the HTML file's directory):

```json
{
    "windows": [
        {
            "scene": {
                "type": "group",
                "children": [
                    {
                        "type": "surface",
                        "title": "Components",
                        "kind": "preview",
                        "args": { "file": "../test/components/index.html", "watch": "ui/*.js" }
                    }
                ]
            }
        }
    ]
}
```

HTML files can reference sibling files via relative paths (e.g. `<script src="ui/index.js">`), and the preview app will serve them. The preview's optional `root` arg (default: the file's folder) bounds the files it serves: `../` paths in an HTML or Markdown file may climb up to it, and a Markdown file's image paths starting with `/` resolve from it, as on GitHub. The `watch` patterns use `filepath.Match` syntax (`*` and `?`, single-level only — no `**` recursive globs).

**For development — connect to an externally running app:**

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

Plugin apps are discovered from `~/.deepscape/apps/<name>/manifest.json` (global) or `<project>/.deepscape/apps/<name>/manifest.json` (per-project, takes priority). See [Plugin Apps](webapi/plugin-apps.md) for the full developer guide.

## Quick Checklist

1. Create a `.deepscape/` directory in the project root.
2. Add a `.json` config holding a `windows` array — one or more windows per file, each with an `id` from `uuidgen`.
3. Give each window a `scene` node — usually a `group` of `surface` tabs (or a `split` to tile a window into panes). Give each tab an `id` too, so re-opening keeps it live.
4. Set each window's `placements` to tile windows across the screen.
5. Use `toolbarHidden` / `trafficLightsHidden` for chrome-less windows.
6. For terminal windows, use `"kind": "terminal"` surfaces.
7. Run `ds open` from the project directory to open all windows (`ds` alone only prints help).
8. After editing a config, run `ds open` again — configs aren't watched; windows whose `id` matches update in place.
