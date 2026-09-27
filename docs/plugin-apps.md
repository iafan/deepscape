---
website-description: Build apps that serve custom rendered content to Deepscape tabs over HTTP.
---

# Plugin Apps

A Deepscape plugin app is any executable that serves rendered content to Deepscape's WebView tabs via HTTP. Plugin apps enable custom file rendering, live previews, and interactive tools that go beyond what a plain browser or terminal tab can do. Deepscape handles the logistics — launching apps on demand, assigning ports to avoid conflicts, and terminating idle processes automatically.

## App Discovery

Plugin apps are installed as directories containing a `manifest.json` and the executable:

```
~/.deepscape/apps/
  preview/
    manifest.json
    ds-preview
```

Per-project apps (under `<project>/.deepscape/apps/`) override global apps with the same name.

### Manifest Format

```json
{
    "name": "preview",
    "command": "./ds-preview",
    "properties": [
        { "key": "file", "label": "File", "type": "path", "required": true, "placeholder": "README.md" },
        { "key": "watch", "label": "Watch globs", "type": "string", "placeholder": "ui/*.js" }
    ]
}
```

| Field             | Type          | Description |
|-------------------|---------------|-------------|
| `name`            | string        | App name (must match the directory name) |
| `command`         | string        | Path to the executable, relative to the manifest directory |
| `properties`      | Property[]    | User-editable arguments (see [Editable Properties](#editable-properties)). A `path`-typed property also marks its key for path resolution. |
| `wallpaperMode`   | bool          | The app can run as a window's toolbar wallpaper (see [Running as a wallpaper](#running-as-a-wallpaper)). Defaults to false. |
| `resolvePathsFor` | string[]      | **Legacy.** Arg keys whose values are file paths. Superseded by a `path`-typed property; used only when an app declares no `properties`. |

### Editable Properties

Each entry in `properties` declares one argument a user can edit from a tab's **Edit…** dialog. The dialog renders a field per property, seeded from the tab's current `args` (or the property's `default`), and writes the edited values back to `args`, which reach the app as the `args` stdin event (see [Applying new arguments](#applying-new-arguments)).

```json
{ "key": "file", "label": "File", "type": "path", "required": true, "placeholder": "README.md", "help": "File to render" }
```

| Field         | Type     | Description |
|---------------|----------|-------------|
| `key`         | string   | The `args` key this property reads and writes. |
| `label`       | string   | Field label; defaults to `key`. |
| `type`        | string   | `string` (default), `path`, `bool`, `number`, `enum`, or `time`. |
| `default`     | string   | Seed value when the tab has no value for `key` yet. |
| `placeholder` | string   | Placeholder shown while the field is empty. |
| `options`     | object[] | Choices for an `enum` field, each `{ "value": …, "label": … }`: the stored value and the text shown for it. Omit them to have the app supply the choices (see below). |
| `required`    | bool     | When true, the dialog blocks OK while the field is blank. |
| `help`        | string   | One-line hint shown beneath the field. |

A `time` property holds a time of day as `HH:MM`; the dialog shows it as a time picker.

An `enum` without `options` is **dynamic**: the dialog asks the running app for its choices with `GET <base>/options/<key>?<args>`, where `<base>` is the app's root (`http://127.0.0.1:<port>/<token>`) and `<args>` are the dialog's current values. The app answers with a JSON array of `{ "value": …, "label": … }`. The dialog asks again whenever another field changes, so one field's choices can depend on another's value. An empty field takes the first choice; a value the app doesn't list shows as a blank choice and is kept unless another is picked.

A `path` property is the single declaration that its arg is a filesystem path: Deepscape resolves non-absolute config values relative to the config directory (as the legacy `resolvePathsFor` did), and expands a leading `~` in values typed into the Edit dialog. An app with no `properties` still edits the title only, and may keep `resolvePathsFor` for path resolution.

## Lifecycle Protocol

Apps communicate with Deepscape via CLI flags and JSON lines on stdout.

Deepscape launches the app with `--port <N>` and `--token <T>`. The app must start an HTTP server on the assigned port and print `{"status":"ready"}` once listening.

The app tracks its own active sessions. When the last session is closed, it prints `{"status":"idle"}`. Deepscape terminates the process after a short grace period — if a new session connects during that window, termination is cancelled.

Deepscape pipes stdin to managed apps and uses it to send structured events (see **Stdin Events** below). When stdin reaches EOF (meaning Deepscape exited, including via `kill -9`), the app must shut down promptly. This ensures no orphan processes are left behind.

The app should handle `SIGTERM` gracefully.

### Stdout Events

```json
{"status":"ready"}
{"status":"idle"}
{"status":"error","message":"failed to start: port 9100 in use"}
{"status":"error","tab":"ABC-123","message":"file not found: /path/to/file.md"}
{"message":{"type":"fetch","url":"raw"},"tab":"ABC-123"}
{"args":{"key":"value"},"tab":"ABC-123"}
```

Errors are app-wide by default. The app may include a `tab` field to report a tab-specific error.

Tab messages (`message` + `tab`) push data to a specific tab's WebView. Deepscape forwards the `message` payload via `window.postMessage()`. The web app listens for `message` events and acts on the payload. This replaces per-tab SSE connections, avoiding WebKit's per-origin connection limit.

Saved args (`args` + `tab`) replace a tab's arguments, as if they were edited in its **Edit…** dialog — typically settings the user picked in the app's own page. `args` is the complete new set, and the tab keeps them across launches. Only a tab running the sending app is changed. The tab then updates as after any edit: the app receives the `args` stdin event, which confirms the save.

### Stdin Events

Deepscape writes newline-delimited JSON events to the app's stdin:

```json
{"event":"close","tab":"abc-123"}
```

| Event   | Description |
|---------|-------------|
| `close` | A tab was closed. The `tab` field contains the tab UUID. The app should clean up the corresponding session. |
| `args`  | A tab's arguments changed — edited in its **Edit…** dialog or a config file, or saved by the app (see Stdout Events). `args` holds the complete new set. Every app must handle it: see [Applying new arguments](#applying-new-arguments). |

```json
{"event":"args","tab":"abc-123","args":{"key":"value"}}
```

### Applying new arguments

When a tab's arguments change, Deepscape doesn't reload the tab or touch its URL; it only sends the app the `args` event. The app applies the new arguments to its session and tells the page with a tab message, and the page brings its own URL up to date, so a later reload (⌘R, or WebKit restarting the page) loads the new arguments rather than the old ones:

- **Update in place** — the page applies the new state, then rewrites its query with `history.replaceState(history.state, '', '?' + query)`. Suited to a page that has something to keep, such as an animation or unsaved work.
- **Reload** — the page calls `location.replace('?' + query)`, reloading on the new arguments without adding a history entry. The simplest correct handler, for a page built from its arguments at load:

```js
window.addEventListener('message', e => {
  if (e.data && e.data.type === 'args') location.replace('?' + e.data.query);
});
```

Here the app sends `{"type":"args","query":"key=value"}`, with `query` the new arguments encoded as a URL query. A page that reloads for the same tab reaches a session the app already holds, so the app should take the arguments from the reloaded page's URL.

When stdin reaches EOF, Deepscape has exited (including via `kill -9`). The app should shut down immediately.

## Running as a wallpaper

An app whose manifest declares `wallpaperMode` can fill the area behind a window's toolbars, chosen under **Personalize… → Wallpaper** (saved as the window's `personalize.background.wallpaper`; see [Configuration Files](configuration-files.md#background)). The dialog shows the app's `properties`, just as a tab's **Edit…** dialog does, and applies changes live.

A wallpaper runs like a tab. Each top-level pane of the window loads its own copy of the page, under a tab UUID of its own, and every copy gets the `args` event when the settings change and `close` when it goes away. The differences:

- **It fills any size.** The toolbar strip may be long and thin, and while it moves between windows it can briefly measure zero wide or tall. The page must lay out for all of these without failing.
- **It takes no clicks.** The tab bar above it receives them. Mouse moves may still reach the page.
- **It knows it's a wallpaper.** `window.deepscape.wallpaperMode` is `true` before the page's scripts run, so the page can leave out anything interactive.
- **Part of it is hidden.** The page reaches a little past the toolbar strip, under the window's content, so the fill has no seam. `window.deepscape.wallpaperInsets` (`{ top, right, bottom, left }`, in points) and the CSS variables `--deepscape-wallpaper-inset-top`, `-right`, `-bottom` and `-left` give how far on each side; they change if the toolbar moves to another edge. Pad by them to keep content in view.
- **It can't save settings.** A stdout `args` event for a wallpaper is ignored; its settings change only in the Personalize dialog.

## URL Structure

Deepscape navigates each plugin tab's WebView to a URL on the app's local HTTP server:

```
http://127.0.0.1:<port>/<token>/<tab-uuid>/?<args>
```

- **port** — assigned by Deepscape via `--port`
- **token** — security token; apps must return 404 when the first path segment doesn't match
- **tab-uuid** — unique identifier for each tab session
- **args** — query parameters from the tab's `args` config field

The trailing slash after the UUID is required — it ensures the browser resolves relative paths correctly. All resource paths in HTML/CSS must be relative, since the app operates under an arbitrary root path.

## Environment Variables

Managed apps receive these environment variables when launched:

| Variable       | Description |
|----------------|-------------|
| `DS_PATH`      | Project directory path (if available) |
| `DS_FOLDER_ID` | 8-character folder identifier |

Apps must not rely on the current working directory — it is undefined. Resolve bundled assets relative to the executable path.

## Nestable Apps via `deepscape://app/`

Apps can embed other apps in iframes using the `deepscape://app/` URL scheme:

```html
<iframe src="deepscape://app/preview/SESSION-ID/?file=README.md"></iframe>
```

Deepscape's WebView intercepts this and redirects to the resolved HTTP URL, automatically injecting the token. The embedding app never needs to know the token or port. If the target app isn't running yet, Deepscape launches it on demand.

Any other `deepscape://` URL (not under `deepscape://app/`) serves bundled resources from the app's `resources/` directory. For example, `deepscape://theme-preview` serves `resources/theme-preview/index.html`.

## Hot Reload

Deepscape watches managed plugin binaries for changes. When a binary is recompiled on disk, Deepscape automatically:

1. Terminates the running process
2. Launches a new instance with a fresh port and token
3. Refreshes all connected tabs to point at the new instance

This happens transparently — no manual window close/reopen needed. Binary changes are debounced (500ms) to handle compilers that touch the output file multiple times during a build.

Hot reload only applies to managed instances. External overrides (via `apps`) are not watched.

## Custom Find

Deepscape injects a default text-search implementation into every WebView using the CSS Highlights API. Plugin apps with structured data can provide their own Find implementation for domain-specific search.

Define `window.deepscapeFindProvider` before the page finishes loading (e.g. in a module that runs at import time):

```typescript
window.deepscapeFindProvider = {
    find(query: string): { total: number, selected: number },
    findNext(): { total: number, selected: number },
    findPrev(): { total: number, selected: number },
    clear(): void,
}
```

| Method | Description |
|--------|-------------|
| `find(query)` | Start a new search. Return the total number of matches and the 0-based index of the selected match. |
| `findNext()` | Advance to the next match. Return updated `{total, selected}`. |
| `findPrev()` | Go to the previous match. Return updated `{total, selected}`. |
| `clear()` | Clear all highlights and reset search state. |

The `selected` value is 0-based. Deepscape's Find bar, keyboard shortcuts (Cmd+G / Cmd+Shift+G), and match count display all work unchanged — they call the provider methods and read the returned values.

When `window.deepscapeFindProvider` is defined, Deepscape skips injecting its default CSS Highlights-based search. Pages without the provider get the default behavior automatically.

## Configuration

See [Configuration Files](configuration-files.md) for the `app`, `args`, and `apps` fields. For developing a plugin app, the `apps` override lets you point Deepscape at a manually-launched instance:

```sh
ds-preview --port 9100 --token x7km2pfa
```

```json
{
    "windows": [
        {
            "apps": {
                "preview": { "url": "http://localhost:9100/x7km2pfa" }
            },
            "scene": {
                "type": "group",
                "children": [
                    { "type": "surface", "title": "README", "kind": "preview", "args": { "file": "../README.md" } }
                ]
            }
        }
    ]
}
```
