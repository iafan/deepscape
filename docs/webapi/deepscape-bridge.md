# Deepscape Bridge (`window.deepscape`)

Pages served over the `deepscape://` scheme get a `window.deepscape` object that
lets them read and write Deepscape's settings and open the native macOS color
picker. It is the JavaScript side of the app's built-in UI (settings window,
plugin app frontends), backed natively by `Deepscape/DeepscapeBridge.swift`.

## Availability

- **Scheme:** `deepscape:` only. On any other origin (`https:`, `file:`, …) the
  bridge is not defined and every native call is rejected with `"Access denied"`.
- **Frame:** main frame only.

A plugin app's page has a `window.deepscape` of its own, with other members:
[`surfaces`](owned-surfaces.md), [`getPathForFile`](file-system-access-api.md#the-files-path-for-plugin-apps)
and, for a wallpaper, [`wallpaperMode` and `wallpaperInsets`](plugin-apps.md#running-as-a-wallpaper).

This scoping is enforced on both sides: the injected script bails out unless
`window.location.protocol === 'deepscape:'`, and the native handler re-checks the
frame's URL scheme and main-frame status on every message.

## API

All methods return a `Promise`.

### `getSettings()` → `Promise<object>`

Resolves with the full settings dictionary: the contents of `~/.deepscape/settings.json` with
defaults filled in, and the selected theme presets' values (`colors.bg.light`, `colors.bg.dark`,
`typography.fontMono`, …).

```js
const settings = await window.deepscape.getSettings();
```

### `getSettingValue(key)` → `Promise<any>`

Resolves with the value for a single settings key (or `null` if unset).

```js
const style = await window.deepscape.getSettingValue('style');
```

### `getDefaultUserAgent()` → `Promise<string>`

Resolves with the user agent Deepscape generates (Safari’s, for the installed version) — what web
views send when no custom user agent is set.

```js
const ua = await window.deepscape.getDefaultUserAgent();
```

### `getAutomationSocket()` → `Promise<string>`

Resolves with the path of this build’s [control socket](../user/automation/control-socket.md), with
the home folder shortened to `~`. The socket exists only while its setting is on.

```js
const path = await window.deepscape.getAutomationSocket();
```

### `setSettingValue(key, value)` → `Promise<any>`

Writes a settings key and resolves with the value that was set. The change is
persisted to `settings.json` and applied live across the app. Colors and typography belong to
theme presets, so setting one of their keys has no effect.

```js
await window.deepscape.setSettingValue('style', 'light');
```

### Theme presets

These serve Settings and the theme editor. `kind` is `colors` or `typography`. `values` are keyed
like `colors.bg` or `typography.fontMono`, with no light or dark suffix.

| Method | Resolves with |
|---|---|
| `getThemePresets()` | `{ colors, typography, selected }`: each kind's presets as `[{ id, name, section }]`, and the selected ids by setting key |
| `loadThemePreset(kind, id)` | `{ id, name, meta, editable, values }`, or `null` if it's missing or unreadable |
| `saveThemePreset(kind, id, values)` | `{ id }`; rejects for a read-only preset |
| `saveThemePresetAs(kind, { name, values, sourceID, replacing })` | `{ id }`, or `{ nameTaken: true }` if the file exists and `replacing` isn't set |
| `renderThemeStylesheet(values)` | `{ css, problems }`: `theme.css` drawn with these values |
| `openThemeEditor()` | nothing; shows the Edit Theme page |

A preset is selected with `setSettingValue('theme.dark', id)`. When presets or the selection change,
the page's `window` gets a `deepscape-themes-changed` event.

### `showColorPicker(color, onChange)` → `Promise<string>`

Opens the shared macOS `NSColorPanel`, seeded with `color` (a `#rrggbb` hex
string). The optional `onChange` callback fires with the new hex color every time
the user adjusts the picker (the panel is continuous). The promise resolves with
the final hex color when the panel closes.

```js
const finalColor = await window.deepscape.showColorPicker('#3366ff', (hex) => {
  document.body.style.background = hex;
});
```

Only one color-picker session is active at a time; opening a new one resolves the
previous session's promise.

## Implementation notes

- The native side (`DeepscapeBridge`) is a `WKScriptMessageHandlerWithReply`
  registered under the message-handler name `deepscape`.
- Settings are stored by `SettingsStore` in `~/.deepscape/settings.json`; the file
  is watched, so external edits and edits made through this bridge stay in sync.
- Color-change callbacks are delivered by evaluating
  `window.deepscape._onColorChange(id, hex)` back in the page.

Next: [UI Components](ui-components.md)
