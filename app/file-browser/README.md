# File Browser

A Deepscape plugin app that lists a folder and its subfolders. Opening a folder enters it, and opening a file shows it in the [preview](../preview/README.md) app, in a pane split off beside the list. Later files load into that same pane. It's built on Deepscape's named targets (`docs/webapi/named-targets.md`), so the preview pane is a real tab that can move to another window or display without losing the link. The list is a `<ds-nav-list>` (`docs/webapi/ui-components.md`), in the theme's colors.

## Build

```
cd app/file-browser && go build -o dist/ds-file-browser .
```

The page (`web/`) is embedded into the binary, so rebuild after changing it. `dist/` is symlinked from `~/.deepscape/apps/file-browser`.

## Args

| Key      | Values | Description |
|----------|--------|-------------|
| `root`   | folder path | The folder to browse. The list never goes above it. Defaults to the project folder (`DS_PATH`), else the home folder. |
| `dir`    | path under `root` | The folder shown, saved as you move, so the tab reopens there. A `..` can't leave `root`. A folder that's gone falls back to its nearest existing parent. |
| `hidden` | `true`, `false` (default) | Show the entries whose names start with a dot. `.` toggles it from the page. |

## How it works

- `<uuid>/?<args>` serves the page, and `<uuid>/list?dir=` lists a folder under the tab's `root` as JSON. The page sorts it: folders first, then names in Finder's order (numbers by value). Below the root, a **Parent folder** row tops the list and goes up a level. Entering a folder selects that row, so Enter goes straight back up. Going up selects the folder you came from.
- A folder shows the folder icon. A file shows a dot sized by the file's size against the folder's other files, on a log scale from the smallest to the largest, since sizes in one folder can span bytes to gigabytes.
- The modification time reads as an age (`3 days ago`, `A few moments ago`), fully opaque for a change just now and fading, on a log scale, to dim at 3 months or older.
- Opening a file calls `window.open('deepscape://app/preview/?file=<path>&root=<root>', 'preview', 'x-deepscape-split=right')`, so the tab's folder is the preview's root: a Markdown file's `/…` and `../` image paths resolve within it. The open file's row keeps a bar at its left edge.
- Moving to another folder shows it at once and saves `dir` on the tab (`<uuid>/save`). Deepscape echoes saved args back as the `args` event. The page skips its own echoes, so a slow echo can't pull it back to a folder it has already left. Args from elsewhere (the Edit dialog, a config file) apply in place, except a new `root`, which reloads the page.
- The folder each tab shows is watched (`pluginkit/watch`), and a change to its entries refreshes the list in place. The selection stays on the same entry, or on the same row when that entry is gone.
- Sessions are keyed by surface UUID and rebuilt from the page URL on every load. The app reports `idle` once the last tab closes.

## Keys

| Key | Action |
|-----|--------|
| `j`/`k`, ↓/↑ | Move the selection |
| `g`/`G`, Home/End | Jump to the first or last entry |
| Enter, `o`, `l`, → | Open the selected entry: enter a folder, preview a file |
| `h`, ←, Backspace | Go up a folder, selecting the one you came from |
| `r` | Reload the folder |
| `.` | Show or hide dotfiles |
| Cmd+C | Copy the selected entry's path, relative to the root |

A click opens an entry too. The Parent folder row goes up like `h`, and the path in the header bar goes back to any folder on it.
