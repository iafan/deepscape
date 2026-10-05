# Deepscape-specific Browser Extensions

Deepscape’s browser runs on WebKit, the engine behind Safari. But an app embedding WebKit gets
only the engine — several things Safari provides on top of it are missing, and some web apps
depend on them. Deepscape adds those back, and adds a few things of its own for apps and local
pages.

## Filling the gaps

| Feature | In Safari | In a plain WebKit view | In Deepscape |
|---|---|---|---|
| **Notifications** (`window.Notification`) | Yes | Missing — sites such as Google Calendar fall back to blocking alerts | Supported. Each site asks once for consent; a notification highlights its tab and, with **Settings → Notifications → Use system notifications** on, shows in Notification Center |
| **Printing** (`window.print()`, ⌘P) | Print panel | Does nothing | Renders the page — honoring print styles and `@page` size — to a PDF in `~/Downloads` and opens it |
| **File System Access** (`showOpenFilePicker`, `showSaveFilePicker`) | Missing | Missing | Supported, with native open and save panels. Writing to a file you only opened asks first. `showDirectoryPicker` isn’t supported |

Notifications work only on secure pages (https, `localhost`, local files) and from a page’s own
frames — not from third-party embeds.

## Beyond Safari

- **Named panes.** A link with `target="name"` or a `window.open(url, "name")` loads into a pane
  carrying that name, creating it the first time and reusing it after. Unlike browser windows,
  named panes are saved with the session and keep their name when moved to another window or
  display. On app pages, `deepscape://` pages and local files, `window.open` can also place the
  new pane as a split beside the opener (`x-deepscape-split=right`), a new tab or a new window, and
  can open other apps’ views (`deepscape://app/<name>/?<args>`). Ordinary websites get named tabs
  only, and their `window.open` stays a normal pop-up. Right-click a named pane’s tab and choose
  **Unlink from Opener** to make it an ordinary tab.
- **App-owned panes.** An app can open hidden browser panes, inject its own scripts into the
  sites in them, and show or hide them beside its tab without reloading — how the Radio app plays
  YouTube streams in the background. An app declares the sites it scripts in its manifest.
- **Custom Find.** An app page can take over ⌘F with its own search, for content where matching
  visible text isn’t enough.
- **Theme and components.** Any page can link `deepscape://theme.css` and the UI components (see
  [Theme and UI framework](theme-and-ui.md)).
- **The Deepscape bridge.** Deepscape’s own `deepscape://` pages, such as Settings, get a
  `window.deepscape` object for reading and changing settings. Other pages don’t.

## Behind the scenes

These need no code from a page, but make Deepscape behave differently from a plain WebKit view:

- Plain `http://` addresses are tried over https first, falling back quietly (see [Working in a
  browser](../browser/README.md)).
- Known tracking redirectors are skipped (**Settings → Browsing → Unwrap tracking URLs**).
- Ad blocking’s element hiding and the letter hints run in an isolated script world, so pages
  can’t see or tamper with them.

The developer reference for each API is in [Web API Extensions](../../webapi/README.md).

Next: [Example Apps](example-apps.md)
