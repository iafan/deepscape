# Apps (Plugins)

Besides web pages and terminals, a Deepscape tab can hold a **plugin app**: a small program that
serves its own pages to the tab — a Markdown preview that reloads as you edit, a file browser, a
git diff viewer, a calendar. Apps are ordinary local web servers, so they can be written in any
language; Deepscape launches them when a tab needs them and stops them when nothing uses them.

An app tab behaves like any other tab: it can be split, moved, detached, saved in a layout and
themed. An app’s pages can also follow Deepscape’s theme as it changes, use Deepscape’s own UI
components, open content in other panes, and run as a window’s wallpaper.

## In this section

- [Theme and UI framework](theme-and-ui.md) — `theme.css`, `default.css` and the UI components
  an app can build on.
- [Deepscape-specific browser extensions](browser-extensions.md) — what Deepscape adds to WebKit,
  compared to Safari.
- [Example apps](example-apps.md) — the apps in the repository, and what each demonstrates.

## Installing apps

Deepscape doesn’t come with apps installed. The Deepscape repository has a set of ready-made ones —
[Example apps](example-apps.md) lists them and shows how to build and install each. An installed app
is a folder holding a `manifest.json` and the app’s executable, placed in one of two locations:

```
~/.deepscape/apps/<name>/          an app available everywhere
<project>/.deepscape/apps/<name>/  an app for one project, shadowing a global one of the same name
```

Deepscape notices a rebuilt executable and restarts the app, refreshing its open tabs.

## Opening an app tab

To open an installed app:

1. Press **⌘T** for a new tab, then **A** (or click **App**). A search field opens with the list
   of your apps.
2. Type the beginnings of words in the app’s name, separated by spaces — *li wa* finds
   `live-wallpapers`.
3. Pick an app with **↑** / **↓** and press **Enter**, or click it. The tab becomes that app.
   **Esc** closes the search instead.

An app opened this way starts with its default settings. If it needs one from you before it has
something to show, such as the file for `preview`, a dialog asks for it first. You can change the
settings later with **Edit…** on the tab menu.

You can also open an app with its settings in place, from a short description of the tab written as
JSON. For example, to preview a project’s README with the `preview` app:

1. Copy this text:

   ```json
   { "type": "surface", "kind": "preview", "args": { "file": "~/my-project/README.md" } }
   ```

2. Press **⌘T** for a new tab, then **⌘V** to paste it.
3. The tab becomes a preview of the file.

`kind` names the app, and `args` holds its settings — here, which file to show. Each app’s settings
are listed in [Example apps](example-apps.md).

The same description works inside a project’s workspace config, so a project can open its app tabs
along with everything else (see [Session / layout config file
format](../technical/config-file-format.md)). Pages can also open app tabs through
`deepscape://app/<name>/?<args>` links (see [Deepscape-specific browser
extensions](browser-extensions.md)), and apps that support it can fill a window’s tab bar background
(see [Window personalization](../look/personalization.md)).

## Editing an app tab

**Edit…** on an app tab’s menu shows a field for each setting the app declares — a file to show,
a folder to list, a feed to read — along with the tab’s title. Changing them updates the app in
place.

## Memory

An app tab’s page runs in its own web process like a browser tab, so it can be recycled and
suspended the same way (see [Memory-based alerts and suspension](../technical/memory.md)). A suspended app tab starts
afresh with its current settings when you open it again.

## Building an app

An app is any executable that:

1. reads `--port <N>` and `--token <T>` from its command line, serves HTTP on that port under
   `/<token>/`, and prints `{"status":"ready"}` once listening;
2. serves each tab at `/<token>/<tab-id>/?<args>`, using relative paths for its resources;
3. reads newline-delimited JSON events on stdin — `close` when a tab closes and `args` when a
   tab’s settings change — and exits when stdin closes. An app can also subscribe to events
   inside Deepscape, such as notifications and terminal programs’ status, in its manifest.

Apps written in Go can use `app/pluginkit` from the Deepscape repository, which handles the whole
protocol. The complete reference — manifest fields, editable properties, events, wallpaper mode,
hot reload and custom Find — is in [Plugin Apps](../../webapi/plugin-apps.md), and [Example apps](example-apps.md)
lists working apps to start from.

Next: [Theme and UI Framework](theme-and-ui.md)
