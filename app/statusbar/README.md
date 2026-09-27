# Statusbar

A Deepscape plugin app that renders a horizontal status bar with configurable widgets showing project info, git state, and custom text. Updates live via fsnotify file watching.

## Widget Config Format

Widgets are defined as a comma-separated string in the tab's `args.widgets` field:

```
type:param=value:param2=value2, type2, type3:flag
```

- Split by `,` for each widget
- Split by `:` for type name and params
- `key=value` for param values; bare key (no `=`) is treated as `key=true`
- Hex colors are written without `#` (e.g. `color=ff0` or `color=88c0d0`) — the `#` is added automatically. RGBA is supported (e.g. `fff8` or `ffffff88`).

Default widget list (when `widgets` arg is omitted):

```
project, spacer:flex, git-branch, git-stats
```

## Widgets

### `text`

Static text label.

| Param   | Default   | Description              |
|---------|-----------|--------------------------|
| `value` | (empty)   | Text to display          |
| `color` | `fg`      | Text color               |
| `bg`    | (none)    | Background color         |
| `bold`  | (flag)    | Bold font weight         |
| `px`    | `8`       | Horizontal padding in px |

### `spacer`

Empty space — fixed width or flexible.

| Param   | Default | Description                          |
|---------|---------|--------------------------------------|
| `flex`  | (flag)  | If set, fills available space (flex:1)|
| `width` | `8`     | Fixed width in px (ignored if flex)  |

### `project`

Displays the project path with a folder icon, writing a path inside the home folder with a leading `~`. The path is the tab's `path` arg (**Project folder** in its Edit dialog).

| Param   | Default  | Description |
|---------|----------|-------------|
| `color` | `text-secondary` | Text color  |

### `git-branch`

Shows the current git branch name (or short hash if detached) with a branch icon. Cached for 500ms.

| Param   | Default   | Description |
|---------|-----------|-------------|
| `color` | `fg` | Text color  |

### `git-stats`

Shows uncommitted file count, insertions, and deletions. Displays a checkmark when the working tree is clean, and "No git repository" when the folder isn't a git work tree (or doesn't exist). Cached for 500ms.

| Param       | Default   | Description              |
|-------------|-----------|--------------------------|
| `fileColor` | `terminal-yellow` | Color for file count     |
| `addColor`  | `terminal-green`  | Color for insertions (+) |
| `delColor`  | `terminal-red`    | Color for deletions (-)  |

## Global Tab Args

These are set alongside `widgets` in the tab's `args` object:

| Arg        | Default                          | Description      |
|------------|----------------------------------|------------------|
| `font`     | `"SF Compact Display", sans-serif` | CSS font family |
| `fontSize` | `15`                             | Font size in px  |

## Tab Definition Examples

Minimal (uses default widgets):

```json
{
    "scene": {
        "type": "group",
        "toolbarHidden": true,
        "children": [
            {
                "type": "surface",
                "title": "Status",
                "kind": "statusbar"
            }
        ]
    },
    "window": {
        "x": 0,
        "y": 0,
        "width": "100%",
        "height": "2.5%"
    },
    "trafficLightsHidden": true
}
```

With custom widgets and branding:

```json
{
    "scene": {
        "type": "group",
        "toolbarHidden": true,
        "children": [
            {
                "type": "surface",
                "title": "Status",
                "kind": "statusbar",
                "args": {
                    "widgets": "text:value=Deepscape:bold:color=fff, spacer:width=4, project, spacer:flex, git-branch, git-stats"
                }
            }
        ]
    },
    "window": {
        "x": 0,
        "y": 0,
        "width": "100%",
        "height": "2.5%"
    },
    "trafficLightsHidden": true
}
```

With version label and custom font size:

```json
{
    "scene": {
        "type": "group",
        "toolbarHidden": true,
        "children": [
            {
                "type": "surface",
                "title": "Status",
                "kind": "statusbar",
                "args": {
                    "widgets": "text:value=v2.1.0:color=888, spacer:flex, git-branch",
                    "fontSize": "13"
                }
            }
        ]
    },
    "window": {
        "x": 0,
        "y": 0,
        "width": "100%",
        "height": "2.5%"
    },
    "trafficLightsHidden": true
}
```
