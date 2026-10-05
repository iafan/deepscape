# Live Wallpapers

A Deepscape plugin app that shows live wallpaper packs from `~/.deepscape/live-wallpapers/`. User docs, including the pack format and the `LiveWallpaper` API: [Example apps → Live wallpaper packs](../../docs/user/apps/example-apps.md#live-wallpaper-packs).

## Build

```
cd app/live-wallpapers && go build -o dist/ds-live-wallpapers .
```

The page and its scripts (`web/`) are embedded into the binary, so rebuild after changing them. `dist/` is symlinked from `~/.deepscape/apps/live-wallpapers`.

## How it works

- **Sessions** are keyed by surface UUID and rebuilt from the page URL's args (`pack`, `wallpaper`, `auto`, `time`; `time` applies only when `auto` is `false`) on every load. Deepscape saves the args with the tab, so the app keeps no state of its own.
- **`<uuid>/`** serves `web/wallpaper.html`, which loads the pack's `index.html` in a same-origin iframe and drives it through `window.LiveWallpaper`.
- **Preview controls** are a self-contained overlay — `web/preview.html`, `preview.css`, `preview.js` and the `time-dial.js` control — hidden until the mouse moves and left out when the page runs as a toolbar wallpaper (`window.deepscape.wallpaperMode`), that drives the wallpaper only through the small `host` interface `wallpaper.js` hands it, never the pack API. **Save** POSTs the picks to `<uuid>/save`; the app merges them over the session's args and prints them as a stdout `args` event, which Deepscape saves on the tab and echoes back as the stdin `args` event — only that echo updates the session, so the controls never show unsaved picks as saved.
- **Live updates** travel as tab messages printed to stdout, which Deepscape posts into the tab. `{"type":"state","state":…,"query":…}` is sent on the stdin `args` event (settings edited in Deepscape, or saved from the preview controls), and the page shows the new settings and writes `query` into its own URL, so a reload keeps them. `{"type":"packs","state":…,"changed":[…]}` is sent whenever the installed packs change: the page refreshes its pickers and leaves the wallpaper alone unless the pack it shows changed (reloaded keeping what's shown) or disappeared (back to the saved settings).
- **Packs** are zips (served straight from the archive) or folders; folders win over a zip of the same name. The folder is watched with FSEvents, including the real paths of symlinked pack folders, since FSEvents doesn't follow symlinks.
- **`properties`** answers the Edit and Personalize dialogs' `pack` and `wallpaper` choices as runtime properties (the manifest's `dynamicProperties`). When a rescan changes the listing — a pack or wallpaper added, removed or renamed — the app prints `properties-changed`, so open dialogs refresh; editing a pack's files only reloads the pages showing it.
