# Session / Layout Config File Format

One JSON format describes every layout in Deepscape:

- **the session** Deepscape saves between launches (`~/.deepscape/session.json`),
- **exported layouts** (**Layout → Export…** in the menu bar, or on a tab’s or window’s menu),
- **project workspaces** — files in a project’s `.deepscape/` folder, opened with `ds open`.

So a session or an exported window can be dropped into a project as its workspace, and a
hand-written config can be opened with **Layout → Import…**.

## Project workspaces

Put one or more `.json` files in a `.deepscape/` folder in a project, then run `ds open` there:

```
my-project/
  .deepscape/
    app.json
    docs.json
```

`ds open` opens every config in the folder, `ds open app` just `app.json`, and `ds open path/to.json`
a specific file. Configs aren’t watched: after editing one, run `ds open` again. A window whose `id`
matches an open window updates in place; other windows open as new ones; windows not in the config
are left alone. `ds close` closes a config’s windows.

## A complete example

```json
{
  "windows": [
    {
      "id": "6F1C2E4A-8B3D-4E5F-9A1B-2C3D4E5F6A7B",
      "placements": [{ "x": 0, "y": 0, "width": "50%", "height": "100%" }],
      "scene": {
        "type": "group",
        "children": [
          {
            "type": "split",
            "id": "project",
            "title": "My project",
            "ownPorts": true,
            "orientation": "horizontal",
            "ratios": [0.6, 0.4],
            "children": [
              {
                "type": "group",
                "toolbarPosition": "left",
                "children": [
                  { "type": "surface", "id": "docs", "title": "Docs", "kind": "preview", "args": { "file": "../README.md" } },
                  { "type": "surface", "id": "app", "title": "App", "initialUrl": "http://localhost:{{DS_PORT_BASE}}", "autoOpen": true }
                ]
              },
              {
                "type": "group",
                "children": [
                  { "type": "surface", "id": "server", "title": "Server", "kind": "terminal", "command": "npm run dev -- --port $DS_PORT_BASE", "autorun": true },
                  { "type": "surface", "id": "shell", "kind": "terminal" }
                ]
              }
            ]
          }
        ]
      }
    }
  ]
}
```

## The file

A JSON object with a `windows` array, listed back to front — the last window ends up on top.

An exported **tab** layout is a bare node instead (see [Nodes](#nodes)). Anywhere a layout is opened, a bare
node and a full file are both accepted: a node opened as a window becomes its content, and a file
opened as a tab contributes its first window’s content.

## Windows

Every field is optional.

| Field | Type | Meaning |
|---|---|---|
| `id` | UUID string | The window’s identity. Re-opening a config updates the open window with this id instead of opening another. Generate one with `uuidgen`; without it, the window opens anew every time |
| `title` | string | The window’s name in the Window menu and Mission Control. Defaults to the config’s file name |
| `initialDir` | path | The window’s project folder: where its terminals start, what `DS_PATH` and the `{{DS_…}}` macros refer to, and which project’s plugin apps it uses. Defaults to the folder containing `.deepscape/`; relative paths resolve against the config’s folder |
| `placements` | array | Where the window goes (see [Placements](#placements)) |
| `alwaysOnTop` | bool | Keep the window above all others |
| `focused` | bool | Make this the focused window once the config opens. Otherwise the last window that isn’t `alwaysOnTop` is |
| `focusable` | bool | `false` leaves the window out of keyboard navigation — useful for a status banner |
| `trafficLightsHidden` | bool | Hide the close, minimize and zoom buttons |
| `style` | `"light"` / `"dark"` | The window’s style (see [Mixed light and dark themes](../look/mixed-light-and-dark.md)) |
| `personalize` | object | Background and tab bar colors (see [Personalization](#personalization)) |
| `apps` | object | Point a plugin app at an instance you run yourself (see [App overrides](#app-overrides)) |
| `scene` | node | The window’s content. Omitted, the window opens with a New Tab |

## Nodes

`scene` is a tree of nodes, with a group or a split at the top. Every node has a `type`: `surface`,
`group` or `split`.

- A **group** is a tab bar with tabs; each of its `children` is one tab.
- A **split** lays its `children` side by side or stacked. Each one is a group or another split; a
  surface needs a group around it to have a tab.
- A **surface** is the content itself: a web page, terminal, plugin app or New Tab.

Since a group’s children can be any node, a tab can hold a whole layout of its own.

### Fields every node can have

| Field | Meaning |
|---|---|
| `title` | The tab label, when the node is a tab. A title given here is fixed; omit it to let the tab label itself from its content |
| `autoTitle` | `true` keeps the label following the content even though a `title` is given |
| `id` | A stable name for the tab, so re-opening the config keeps the tab — and its live page or shell — instead of rebuilding it. Give every tab an `id` in a config you’ll re-open |
| `style` | `"light"` or `"dark"` for this tab and everything in it |
| `ownPorts` | `true` gives the tab [ports](#ports) of its own, for everything in it |

### Surface fields

| Field | Kinds | Meaning |
|---|---|---|
| `kind` | all | `"browser"` (the default), `"terminal"`, `"new"` (a tab type selector), or a plugin app’s name |
| `initialUrl` | browser | The tab’s starting URL: a web address, a file path (relative to the config’s folder), or a `data:text/html,…` URL for inline HTML. Makes it a pinned tab — it always reopens here |
| `currentUrl` | browser | Where the tab was; written by Deepscape on save and used only without `initialUrl` |
| `autoOpen` | browser | Load the page as soon as the tab opens. Default `false`: a tab with an `initialUrl` waits behind a card until you open it |
| `injectScripts` | browser | JavaScript files run in the page at document start, relative to the config’s folder; `https://` URLs load as external scripts. Wrap each in a function to avoid clashing with the page |
| `command` | terminal | A command to run instead of an interactive shell, through your login shell |
| `autorun` | terminal | Run `command` as soon as the tab opens. Default `false`: the command waits behind a card |
| `initialDir` | terminal | Where the terminal starts, relative to the config’s folder; always wins over `currentDir` |
| `currentDir` | terminal | Where the shell was; written by Deepscape on save |
| `sendSequence` | terminal | Keystrokes to send once the terminal starts (see below) |
| `args` | plugin app | The app’s settings by name: `true` or `false` for an on/off setting, a number for a number setting, and a string for the rest. Deepscape saves them all as strings, and reads those too. Values of path settings resolve against the config’s folder |
| `zoom` | browser, terminal, plugin app | The tab’s zoom factor — `1` is actual size, `1.2` is 120%. A terminal scales its font size. Written by Deepscape on save when you’ve zoomed the tab |

Deepscape also writes `target`, `targetScope` and `detachLinkID` to keep named panes and popped-out
tabs linked, and `portBase` and `syncFile` to keep a tab’s ports and
[file](../layouts/synced-tabs.md) in the session; they aren’t meant to be written by hand.

`sendSequence` is a list of steps, each one of:

- `{ "text": "…" }` — type the text;
- `{ "press": "enter" }` — press and release a key; modifiers join with `+`, as in `"ctrl+c"`
  (`ctrl`, `shift`, `alt`/`opt`, `cmd`);
- `{ "keydown": "…" }` / `{ "keyup": "…" }` — press or release a key on its own;
- `{ "pause": 200 }` — wait that many milliseconds.

### Group fields

| Field | Meaning |
|---|---|
| `children` | The tabs |
| `selected` | Which tab is selected at first, counting from 0 |
| `active` | `true` on the group that has focus at first (at most one per window) |
| `toolbarStyle` | `"large"`, `"compact"` or `"tiny"` |
| `toolbarPosition` | `"top"`, `"bottom"`, `"left"` or `"right"` |
| `toolbarWidth` | The sidebar’s width in points, for `left` and `right` (default 200) |
| `toolbarHidden` | Hide the tab bar; applies only while the group holds a single tab |

Omitted tab bar fields use **Settings → Toolbar Appearance**. The window’s main tab bar is the root
group’s.

### Split fields

| Field | Meaning |
|---|---|
| `orientation` | `"horizontal"` — children side by side, left to right; `"vertical"` — stacked, top to bottom |
| `children` | The panes |
| `ratios` | Each child’s share of the space, such as `[0.6, 0.4]`. Omitted, they’re equal |

## Placements

A list of places for the window, most preferred first. The first one whose display is connected
wins; if none is, the first applies to the display you last used.

| Field | Meaning |
|---|---|
| `display` | A display’s UUID, from `ds list displays`. Omit it for “whichever display the window opens on” |
| `desktop` | A desktop’s UUID on that display, from `ds list desktops`. The window opens there without switching you to it |
| `x`, `y` | Position from the top-left corner of the screen’s usable area (below the menu bar, beside the Dock) |
| `width`, `height` | Size |

Each of `x`, `y`, `width` and `height` is points (`1200`), a percentage (`"50%"`) or a fraction
(`"1/3"`) of the usable area. Omitted values use **Settings → Default Window Geometry**. Each window is
inset by **Settings → Window Appearance → Window inset**. Deepscape itself writes percentages, so a
saved position scales with the display.

Where you move a window afterwards is remembered in the session, not written back to the config.

## Personalization

```json
"personalize": {
  "background": { "gradient": { "start": "#3b82f680", "end": "#8b5cf600" } },
  "tabBar": { "activeButtonBackground": "#3b82f6ff", "activeButtonText": "#ffffffff" }
}
```

`background` is one of:

- `{ "solid": "#RRGGBBAA" }`
- `{ "gradient": { "start": "#…", "end": "#…" } }` — `start` at the tab bar, `end` toward the
  content; either may be left out to fade to transparent
- `{ "image": "path.png" }` — absolute, `~`-based, or relative to the config’s folder
- `{ "wallpaper": { "app": "live-wallpapers", "args": { "auto": true } } }` — a plugin app that
  can run as a wallpaper, with its settings

`tabBar` can set `background`, `inactiveButtonBackground`, `inactiveButtonText`,
`activeButtonBackground` and `activeButtonText`. Colors are `#RRGGBB` or `#RRGGBBAA`.

## Macros

Browser URLs and app `args` can use these, expanded when the config opens:

| Macro | Value |
|---|---|
| `{{DS_PATH}}` | The project folder |
| `{{DS_PATH_URLENCODED}}` | The project folder, URL-encoded |
| `{{DS_FOLDER_ID}}` | A stable 8-character id for the project folder |

Terminals get `DS_PATH` and `DS_FOLDER_ID` as environment variables.

## Ports

A node with `"ownPorts": true` is a tab with 10 ports of its own, which no other tab has and no program
was using when the tab opened. Everything inside the tab can refer to them:

| In a browser address or app `args` | In a terminal | Port |
|---|---|---|
| `{{DS_PORT_BASE}}` | `$DS_PORT_BASE` | The first, such as 7200 |
| `{{DS_PORT_1}}` … `{{DS_PORT_9}}` | `$DS_PORT_1` … `$DS_PORT_9` | The other nine, such as 7201 … 7209 |

So a dev server started in a terminal and a browser tab pointed at it agree on the port, and every tab
opened from the same layout runs its own server.

- A **tab** layout that uses these names gets its ports without `ownPorts`.
- Ports don’t nest. A layout opened inside a tab with ports uses that tab’s.
- Exporting or copying a tab writes the names back in place of its port numbers, in addresses on this Mac
  (`localhost`, `*.localhost`, `127.0.0.1`, `[::1]` and the Mac’s own `.local` name). Other addresses are
  saved as they are. An exported session keeps the numbers.
- `http://{{DS_FOLDER_ID}}.localhost:{{DS_PORT_BASE}}` also gives each project its own cookies and storage.

## App overrides

```json
"apps": { "preview": { "url": "http://localhost:9100/devtoken1" } }
```

Makes this window’s `preview` tabs use an app instance you started yourself — with a debugger, for
example — at that address, including its token. Deepscape then doesn’t launch or restart that app.

## Paths

Relative paths in a config resolve against the config file’s folder: file paths in `initialUrl` and
`currentUrl`, `injectScripts`, a window’s or terminal’s `initialDir`, `currentDir`, path settings in
`args` (a wallpaper app’s included), and a personalization image. A layout pasted from the clipboard
resolves them against your home folder. A path starting with `~` is always in your home folder.
