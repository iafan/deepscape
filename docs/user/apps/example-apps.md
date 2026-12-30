# Example Apps

The Deepscape repository’s `app/` folder holds working apps, each a small Go server with its pages
embedded. They double as starting points for your own. To install one, build it and place its
`dist/` folder at `~/.deepscape/apps/<name>/` (a symlink works):

```sh
cd app/calendar && go build -o dist/ds-calendar .
ln -s "$PWD/dist" ~/.deepscape/apps/calendar
```

Apps with a `frontend/` folder (`preview`, `notes`, `codespace`) need `npm install && npm run
build` there first.

## Everyday tools

| App | What it does | Settings |
|---|---|---|
| `preview` | Shows a file and reloads it when it changes: Markdown rendered GitHub-style with syntax highlighting and Mermaid diagrams, HTML as is, PDFs and images, video and audio in a player, and any other text file as highlighted source | **File**, **Root folder** — where a Markdown file’s `/…` image paths start, and the furthest up a Markdown or HTML file’s `../` paths reach (default: the file’s folder), **Watch globs** — other files whose changes reload it |
| `file-browser` | Lists a folder; opening a file shows it in a `preview` pane split off beside the list, and later files load into that same pane, whose **Root folder** is the list’s folder | **Folder**, **Show hidden files** |
| `git-diff` | Lists a repository’s uncommitted changes; clicking a file opens its diff in a pane beside the list | **Repository folder** |
| `notes` | A WYSIWYG Markdown editor that saves plain Markdown files and reloads them when they change | **File** |
| `draw` | Freehand drawing on an infinite canvas, on a blank page or over an existing SVG; reloads the file when it changes | **File** |
| `statusbar` | A one-line status bar of widgets — project path, git branch, change counts, text — updating live | **Project folder**, **Widgets**, **Font**, **Font size** |

## Reading and listening

| App | What it does | Settings |
|---|---|---|
| `hackernews` | A Hacker News feed; a story opens its discussion and its article in panes beside the list | **Feed**, **Layout** |
| `radio` | Internet radio stations as a carousel of cards; YouTube streams play in a hidden browser pane the app owns | — |

## Wallpapers and decoration

These can also fill a window’s tab bar background (**Personalize… → Wallpaper**).

| App | What it does | Settings |
|---|---|---|
| `live-wallpapers` | Scenes drawn by the time of day, from wallpaper packs (see below) | **Pack**, **Wallpaper**, follow the clock or a fixed **Time** |
| `calendar` | The current month with today highlighted | **Week starts on** |
| `banner` | A line of text turned to read up the page’s left edge | **Text**, **Font**, **Size**, offsets and colors |
| `agent-tower` | A pixel-art tower where each tab whose terminal program reports its status — a coding agent, say — gets a floor, and its agent types, thinks, waves for your answer, celebrates, sulks, sleeps and works out there; lit by the time of day, with weather and seasons | **Lighting**, **Demo tenants** |

## For developers

| App | What it shows |
|---|---|
| `codespace` | A 3D graph of the types in a source file and how they relate |
| `surfaces-demo` | App-owned panes: opening hidden browser panes, scripting them and logging their events |
| `event-listener` | A live log of Deepscape’s events — notifications, web page dialogs, terminal programs’ status — each with its details |

## What each one demonstrates

- **Named panes** — `file-browser`, `git-diff` and `hackernews` open content in panes beside
  themselves and reuse them.
- **The navigable list** — `file-browser`, `git-diff` and `hackernews` build their lists with
  `<ds-nav-list>`.
- **Theme only** — `calendar` styles itself entirely with `theme.css` and `default.css`.
- **Wallpaper mode** — `live-wallpapers`, `calendar`, `banner` and `agent-tower`.
- **Settings supplied at run time** — `live-wallpapers` lists the installed packs and their
  wallpapers in its Edit dialog.
- **App-owned panes** — `radio` and `surfaces-demo`.
- **A bundled frontend build** — `preview`, `notes` and `codespace` embed a compiled frontend.
- **Documents** — `draw` and `notes` edit files through `app/pluginkit/document`, which saves them,
  reloads them when they change, and shows open and save dialogs with the [File System Access
  API](../../webapi/file-system-access-api.md).
- **Host events** — `event-listener` subscribes to every event type in its manifest;
  `agent-tower` only to terminal programs’ status (`programStatus`).

## Live wallpaper packs

`live-wallpapers` shows packs from `~/.deepscape/live-wallpapers/`. Each pack is a `.zip` file or a
folder holding an `index.html`, a `manifest.json` that names the pack and lists its wallpapers, and
whatever resources the page uses. Packs are picked up as they’re added, removed or replaced. A
folder wins over a zip of the same name, so a working copy of a pack can stand in for an installed
one.

In a tab, moving the mouse over it shows preview controls — pack and wallpaper pickers, a time
dial and an **Auto** toggle. **Save** keeps what they show as the tab’s settings; **Reset** goes
back to the saved ones.

A pack’s page exposes `window.LiveWallpaper` with `activate(id)`, `setTime(minutes, { ease })`,
`setAuto()` and `getState()`, and reads optional `scene` and `time` query parameters for its first
frame. It must lay out at any size, including zero width or height.

Next: [Stored Session and Settings](../storage/README.md)
