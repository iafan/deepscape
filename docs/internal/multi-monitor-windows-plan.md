# Multi-Monitor Windows and a Unified Workspace Schema

Deepscape manages window geometry itself (windows are non-movable so tab-strip drags don't move
them), so it has to do what macOS does for ordinary apps: remember where each window sits on each
display and put it back when that display returns. This plan also unifies the session file and
project configs into one schema.

## Schema

`session.json`, project configs (`.deepscape/*.json`) and exported sessions share one shape — a
**workspace**, a list of windows:

```jsonc
{
  "windows": [                                   // back-to-front: the last entry ends up on top
    {
      "id": "6F1C2E4A-…",                         // UUID; optional in configs
      "title": "dev",                             // optional
      "initialDir": "/Users/me/src/app",          // optional; relative resolves against the config's directory
      "placements": [                             // most preferred first, at most 4
        { "display": "37D8832A-…", "x": "2.656%", "y": "2.574%", "width": "95.703%", "height": "97.5%" },
        { "x": "0%", "y": "0%", "width": "50%", "height": "100%" }
      ],
      "scene": { … },
      "alwaysOnTop": …, "focused": …, "focusable": …, "trafficLightsHidden": …,
      "personalize": …, "style": …, "apps": …
    }
  ]
}
```

There are no references between files: a window is always stored inline.

## Placements

- `display` is the display UUID (`CGDisplayCreateUUIDFromDisplayID`), stable across reboots and
  ports. It is optional; an entry without it is treated like one whose display isn't connected.
- `x`/`y` are offsets from the top-left of the display's visible frame; `width`/`height` are the
  window size. Written as percentages of the visible frame with 3 decimal places; any
  `DimensionValue` (points, `"50%"`, `"1/2"`) is accepted on read. `windowInset` applies on top.
- **Resolve**: the first entry whose display is connected wins; otherwise the first entry on
  `lastActiveScreen` (the screen of the Deepscape window that most recently became key).
- **User move/resize** (including dragging onto another display): update that display's entry and
  promote it to the front.
- **OS-induced move** (a display was disconnected and macOS evacuated the window): update the
  entry for the display it landed on, without promoting it.
- **Display reconnect**: every window re-resolves, so windows whose front entry is on the returning
  display move back to it.
- At most 4 entries per window; the least preferred drops.

## Opening, closing, sessions

- `ds open file.json` merges the file's windows into the open set: a matching UUID updates that
  window (scene and placements); anything else (unknown or missing UUID) opens a new window.
  Windows not in the file are untouched. A config without UUIDs opens new windows on every open.
  `ds open <dir>` does this for every `.json` in the folder.
- No file watching. The `deepscape` skill tells the agent to run `ds open <file>` when it has
  finished editing a config.
- `ds close file.json` closes the open windows whose UUIDs appear in the file.
- `initialDir` is the window's starting directory and project: it drives the terminal default cwd, `DS_PATH` /
  `DS_PORT_BASE`, per-project plugin app instances and the web scheme handler. A config that
  omits it gets the config's project (the parent of `.deepscape/`); a relative value resolves
  against the config's directory. It is saved in the session, so it survives relaunch.
- Title: the window's `title` if present; otherwise the config's file name (without `.json`) when
  opened from a config, and absent when restored from a session entry without one (the window then shows the app name).
- `session.json` is a snapshot of every open window with its live state (tabs, terminal cwds,
  placements). Launch restore, `ds open` and Import Session share one merge path.
- "Save layout as config" writes the same window shape, including its UUID, so a later `ds open`
  of that file updates the window if it's still open.

## Implementation (as built)

1. Schema: `Workspace { windows }` (`Workspace.swift`); `WindowConfig` gains `id`, `title`,
   `initialDir`, `placements`, and drops `window`/`WindowFrame` and the `accentColors` legacy
   decode. Layout import still accepts a bare `PaneConfig` for tab layouts.
2. `WindowPlacement.swift`: the placement model, % encoding, and the
   `WindowPlacements` resolve/record rules. `WindowPlacementTracker.swift` replaces
   `WindowFrameRestorer`. A display-less entry is dropped once the window records a real position.
3. `WindowManager.open` / `close` (`WindowManager+Workspace.swift`) is the single path for launch
   restore, `ds open` and Import Session. Copy/paste and import of a window layout drop the id,
   so they duplicate rather than update.
4. `ConfigSyncManager` became `ConfigFileHandler`: no watchers, mtime cache or directory diffing;
   `WindowController.configPath` is replaced by persisted `title` and `initialDir`.
5. `SessionManager` and `LayoutIO.currentWindowConfig` write id, title, initialDir and placements.
6. The default-frame settings fill any placement field that's omitted (`WindowPlacement.frame(on:)`).
7. Terminal surface fields are `initialDir` / `currentDir` (were `initialWorkingDirectory` /
   `workingDirectory`), matching the window-level `initialDir` and the browser's
   `initialUrl` / `currentUrl`.
8. Docs: `configuration-files.md`, `skill.md` (explicit `ds open` step, always set `id`), and the
   config examples in the other docs.
9. Migration: `~/.deepscape/migrate-session.mjs infile outfile` — unwraps `layout`, assigns UUIDs,
   converts `window` to a display-less placement (kept in points; the app rewrites it as % with a
   display UUID on its first save), rewrites `accentColors` as `personalize`, renames the
   directory fields, and wraps a bare single-window config as `{ "windows": [ … ] }`. `configPath`
   entries have no inline equivalent and are dropped with a warning. Safe to re-run on a file
   already in the new schema.
