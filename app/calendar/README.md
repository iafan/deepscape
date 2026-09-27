# Calendar

A Deepscape plugin app that shows the current month, with today highlighted, centered on the page, styled by Deepscape's theme (`deepscape://theme.css` and `default.css`).

## Build

```
cd app/calendar && go build -o dist/ds-calendar .
```

The page (`web/`) is embedded into the binary, so rebuild after changing it. `dist/` is symlinked from `~/.deepscape/apps/calendar`.

## Args

| Key         | Values | Description |
|-------------|--------|-------------|
| `weekStart` | `monday` (default), `sunday` | The first column of the month grid. |

## How it works

- `<uuid>/?<args>` serves the page, filling the view. As a toolbar wallpaper (`window.deepscape.wallpaperMode`) the calendar is scaled to fit a padded page — padded further by the edges Deepscape hides (`--deepscape-wallpaper-inset-*`) — and sits at its bottom instead of its center.
- Changed args arrive as the stdin `args` event; the app pushes the new state to the page as a `{"type":"state","state":…,"query":…}` tab message, and the page re-renders and writes `query` into its own URL instead of reloading.
- Sessions are keyed by surface UUID and rebuilt from the page URL's args on every load, so the app keeps no state of its own. A session ends on the stdin `close` event; the app reports `idle` when none are left.
