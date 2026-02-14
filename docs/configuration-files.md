# Configuration Files

Deepscape can be configured using a JSON file that controls window layout, tabs, and appearance.

## Location

Place a configuration file at `.deepscape/config.json` inside any directory. When you run `ds` from that directory, Deepscape will automatically pick it up.

```
my-project/
  .deepscape/
    config.json
  ...
```

You can also pass an explicit path to a config file:

```
ds /path/to/config.json
```

## Format

The configuration file is a JSON object. All fields are optional — omit any field to use the default.

```json
{
    "tabs": [
        { "title": "Dashboard", "url": "https://example.com" },
        { "title": "Docs", "url": "https://docs.example.com" }
    ],
    "window": {
        "x": 100,
        "y": 100,
        "width": 1200,
        "height": 800
    },
    "alwaysOnTop": false,
    "compactToolbar": false,
    "toolbarHidden": false,
    "trafficLightsHidden": false
}
```

## Parameters

### `tabs`

An array of tabs to open. Each tab has:

| Field   | Type   | Description            |
|---------|--------|------------------------|
| `title` | string | Label shown in the tab bar |
| `url`   | string | URL to load            |

If omitted, the window opens with no tabs (blank page).

### `window`

Controls the window position and size. All sub-fields are optional — omitted values keep the system default.

| Field    | Type   | Description                          |
|----------|--------|--------------------------------------|
| `x`      | number | X position of the window (points)    |
| `y`      | number | Y position of the window (points)    |
| `width`  | number | Window width (points)                |
| `height` | number | Window height (points)               |

### `alwaysOnTop`

Type: `boolean`. Default: `false`.

Keep the window floating above all other windows.

### `compactToolbar`

Type: `boolean`. Default: `false`.

Use a compact toolbar style (smaller height).

### `toolbarHidden`

Type: `boolean`. Default: `false`.

Hide the toolbar entirely. When hidden, you can still drag the window by grabbing it near the top edge — the cursor will change to a hand. Right-clicking the title bar area opens a context menu for tab switching and settings.

### `trafficLightsHidden`

Type: `boolean`. Default: `false`.

Hide the window traffic light buttons (close, minimize, zoom).

## Example

A monitoring dashboard that stays on top with a compact toolbar:

```json
{
    "tabs": [
        { "title": "Grafana", "url": "https://grafana.internal:3000" },
        { "title": "Logs", "url": "https://kibana.internal:5601" }
    ],
    "window": {
        "width": 900,
        "height": 600
    },
    "alwaysOnTop": true,
    "compactToolbar": true
}
```
