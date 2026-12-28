# Configuration File

When you change something in **Settings** (⌘,), Deepscape writes it to
`~/.deepscape/settings.json`. Because it’s a plain JSON file, you can also edit it by hand, copy it
to another Mac, or keep it under version control.

Each setting is stored under its **key**, the name Settings shows beneath each row:

```json
{
  "leaderKeyModifier": "option",
  "memory.tabLimitGB": 5,
  "style": "dark",
  "theme.dark": "my-mocha",
  "theme.light": "builtin:default-light"
}
```

`theme.light`, `theme.dark` and `theme.typography` name the chosen presets. For one of your own, that’s
its filename without `.json`.

## Editing it by hand

The file is watched: save it and Deepscape applies the change right away, as if you had changed it
in Settings. A key you delete goes back to its default. Settings writes the file back with every
known key filled in and sorted, so it doubles as a list of everything you can set.

A setting chosen from a list (a drop-down in Settings) only takes one of that list’s values. If the
file holds anything else — a mistyped value, or an option a newer version removed — Deepscape
replaces it with the first option in the list, and notes the change in the session log.

Keys Deepscape doesn’t recognize — left over from an older version, or mistyped — are kept in the
file and listed in the session log at launch.

## Not stored here

- **Colors and fonts** are in theme files, in `~/.deepscape/themes/` (see
  [Theme support](../look/themes.md#theme-files)). An older version kept them in this file. Deepscape
  moves any you had changed into presets of your own, and keeps the old file as
  `settings-before-themes.json`.
- **Per-window and per-tab choices** — a window’s style, personalization or always-on-top, a tab’s
  style, starting URL or command — belong to the layout, and are stored in the session and in
  exported layouts (see [Session file](session-file.md)).
- **The leader keymap** is `~/.deepscape/keyboard.json`, which, when present, replaces the built-in
  keymap. It’s read at launch (see [Common keyboard shortcuts](../look/keyboard-shortcuts.md)).
- **Terminal configuration** is generated from these settings; Ghostty’s own config files are
  never read (see [Terminal configuration options](../terminal/configuration.md)).

Next: [Session File](session-file.md)
