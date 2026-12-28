# Banner

A Deepscape plugin app that shows a line of text in a chosen font, size and colors, turned a quarter turn so it reads bottom to top up the page's left edge, starting at its bottom-left corner.

## Build

```
cd app/banner && go build -o dist/ds-banner .
```

The page (`web/`) is embedded into the binary, so rebuild after changing it. `dist/` is symlinked from `~/.deepscape/apps/banner`.

## Args

| Key          | Values | Description |
|--------------|--------|-------------|
| `text`       | string | The text shown. |
| `font`       | `accent`, `regular` (default), `mono` | A theme font, following Settings → Theme → Typography. |
| `size`       | number (default `48`) | Font size in points. |
| `xOffset`    | number (default `0`) | Points to shift the text right from the corner; negative shifts it left. |
| `yOffset`    | number (default `0`) | Points to shift the text up from the corner; negative shifts it down. |
| `color`      | `#RRGGBBAA` | Text color, with alpha; empty or invalid uses the theme's. |
| `background` | `#RRGGBB` | Page color; empty or invalid uses the theme's. |

## How it works

- `<uuid>/?<args>` serves the page. As a toolbar wallpaper the text's corner moves in by the edges Deepscape hides (`--deepscape-wallpaper-inset-*`), so it stays in view.
- Changed args arrive as the stdin `args` event; the app pushes the new state to the page as a `{"type":"state","state":…,"query":…}` tab message, and the page re-renders and writes `query` into its own URL instead of reloading.
- Sessions are keyed by surface UUID and rebuilt from the page URL's args on every load, so the app keeps no state of its own. A session ends on the stdin `close` event; the app reports `idle` when none are left.
