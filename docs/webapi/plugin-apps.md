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
        { "key": "file", "label": "File", "type": "file", "required": true, "placeholder": "README.md" },
        { "key": "watch", "label": "Watch globs", "type": "string", "placeholder": "ui/*.js" }
    ]
}
```

| Field             | Type          | Description |
|-------------------|---------------|-------------|
| `name`            | string        | App name (must match the directory name) |
| `command`         | string        | Path to the executable, relative to the manifest directory |
| `properties`      | Property[]    | User-editable arguments (see [Editable Properties](#editable-properties)). A `file`- or `folder`-typed property also marks its key for path resolution. |
| `dynamicProperties` | bool        | The running app refines `properties` at runtime (see [Runtime properties](#runtime-properties)). Defaults to false. |
| `wallpaperMode`   | bool          | The app can run as a window's toolbar wallpaper (see [Running as a wallpaper](#running-as-a-wallpaper)). Defaults to false. |
| `surfaces`        | object        | The app's page can own browser panes and script them (see [App-Owned Surfaces](owned-surfaces.md)). |
| `events`          | string[]      | Deepscape event types the app receives as the stdin `host` event, or `["*"]` for all (see [Host events](#host-events)). Defaults to none. |

### Editable Properties

Each entry in `properties` declares one argument a user can edit from a tab's **Edit…** dialog. The dialog renders a field per property, seeded from the tab's current `args` (or the property's `default`), and writes the edited values back to `args`, which reach the app as the `args` stdin event (see [Applying new arguments](#applying-new-arguments)).

```json
{ "key": "file", "label": "File", "type": "file", "required": true, "placeholder": "README.md", "help": "File to render" }
```

| Field         | Type     | Description |
|---------------|----------|-------------|
| `key`         | string   | The `args` key this property reads and writes. |
| `label`       | string   | Field label; defaults to `key`. |
| `type`        | string   | `string` (the default, a single line of text), `file`, `folder`, `bool`, `number`, `enum`, `time`, `rgbColor`, `rgbaColor`, or `font`. |
| `default`     | string   | Seed value when the tab has no value for `key` yet. |
| `placeholder` | string   | Placeholder shown while the field is empty. |
| `options`     | object[] | Choices for an `enum` field, each `{ "value": …, "label": … }`: the stored value and the text shown for it. Omit them to have the app supply the choices (see [Runtime properties](#runtime-properties)). |
| `required`    | bool     | When true, the dialog blocks OK while the field is blank. |
| `help`        | string   | One-line hint shown beneath the field. |

A `time` property holds a time of day as `HH:MM`; the dialog shows it as a time picker.

An `rgbColor` property holds an opaque color as `#RRGGBB`, and an `rgbaColor` property a color with alpha as `#RRGGBBAA`; the dialog shows a color well, with opacity for `rgbaColor`. An empty value means the app's own default, and **Reset** returns a picked color to it.

A `font` property holds one of the theme's fonts, picked from a list: `accent`, `regular` or `mono`. A page that links `deepscape://theme.css` gets the font's family as `var(--deepscape-font-<value>)`, which follows Settings → Theme → Typography. A value that names none of them shows as the property's `default`, or as `regular` when that isn't a theme font either.

A value an `enum`'s choices don't include shows as a blank choice and is kept unless another is picked.

A `file` or `folder` property is the single declaration that its arg is a filesystem path. The dialog shows it as a text field with a **Choose…** button, which opens an Open panel — files only for `file`, folders only for `folder` — and fills in the absolute path picked. In a config, Deepscape resolves its value relative to the config directory unless it is absolute or starts with `~` (the home folder), and a value typed into the Edit dialog expands a leading `~` too. An app with no `properties` edits the title only.

### Runtime properties

Some of what a dialog shows can only come from the running app — choices that depend on what's installed, or on another field's value. An app whose manifest sets `dynamicProperties` supplies it: the dialog asks with `GET <base>/properties?<args>`, where `<base>` is the app's root (`http://127.0.0.1:<port>/<token>`) and `<args>` are the dialog's current values, launching the app if needed. The app answers with a JSON array of updates to the properties its manifest declares, each naming a property by `key`:

```json
[
    { "key": "pack", "options": [{ "value": "landscapes", "label": "Landscapes" }] },
    { "key": "wallpaper", "options": [{ "value": "coastline", "label": "Coastline" }] }
]
```

Each field an update sets — `label`, `placeholder`, `options` or `help` — replaces the declared one; an update for a key the manifest doesn't declare is ignored. The manifest stays the only declaration of what a property stores, so an update can't change its `type`, and it can't change its `default` or `required` either, which the dialog applies as it opens. The dialog shows the manifest's properties at once and lays the app's answer over them when it arrives.

The dialog asks again whenever a field changes, so one field's choices can follow another's value, and whenever the app reports `properties-changed` on stdout (see [Stdout Events](#stdout-events)) — for instance when something it lists is installed or removed. An `enum` whose choices come from the app (it declares no `options`) and whose value isn't among them — empty, or left over from a choice the app no longer lists — takes the first choice, so the app should show its first choice for such a value too.

## Lifecycle Protocol

Apps communicate with Deepscape via CLI flags and JSON lines on stdout.

Deepscape launches the app with `--port <N>` and `--token <T>`. The app must start an HTTP server on the assigned port and print `{"status":"ready"}` once listening.

The app tracks its own active sessions. When the last session is closed, it prints `{"status":"idle"}`. Deepscape terminates the process after a short grace period — if a new session connects during that window, termination is cancelled.

Deepscape pipes stdin to managed apps and uses it to send structured events (see **Stdin Events** below). When stdin reaches EOF (meaning Deepscape exited, including via `kill -9`), the app must shut down promptly. This ensures no orphan processes are left behind.

The app should handle `SIGTERM` gracefully, saving what it hasn't: Deepscape sends it to stop an idle app, and to
replace a rebuilt one while its tabs are open. In Go, `pluginkit.Hooks.OnExit` runs in both cases and at EOF.

### Stdout Events

```json
{"status":"ready"}
{"status":"idle"}
{"status":"error","message":"failed to start: port 9100 in use"}
{"status":"error","tab":"ABC-123","message":"file not found: /path/to/file.md"}
{"message":{"type":"fetch","url":"raw"},"tab":"ABC-123"}
{"args":{"key":"value"},"tab":"ABC-123"}
{"status":"properties-changed"}
```

Errors are app-wide by default. The app may include a `tab` field to report a tab-specific error.

Tab messages (`message` + `tab`) push data to a specific tab's WebView. Deepscape forwards the `message` payload via `window.postMessage()`. The web app listens for `message` events and acts on the payload. This replaces per-tab SSE connections, avoiding WebKit's per-origin connection limit.

`properties-changed` tells Deepscape that the app's [runtime properties](#runtime-properties) are stale: every open dialog showing the app's properties asks for them again.

Saved args (`args` + `tab`) replace a tab's arguments, as if they were edited in its **Edit…** dialog — typically settings the user picked in the app's own page. `args` is the complete new set, and the tab keeps them across launches. Only a tab running the sending app is changed. The tab then updates as after any edit: the app receives the `args` stdin event, which confirms the save.

### Stdin Events

Deepscape writes newline-delimited JSON events to the app's stdin:

```json
{"event":"close","tab":"abc-123"}
```

| Event   | Description |
|---------|-------------|
| `close` | A tab was closed or suspended. The `tab` field contains the tab UUID. The app should clean up the corresponding session. A suspended tab that's opened again gets a fresh page load with its current args, so an app that derives its per-tab state from the args loses nothing. |
| `args`  | A tab's arguments changed — edited in its **Edit…** dialog or a config file, or saved by the app (see Stdout Events). `args` holds the complete new set. Every app must handle it: see [Applying new arguments](#applying-new-arguments). |
| `host`  | Something happened in Deepscape, of a type the manifest's `events` lists — see [Host events](#host-events). |

```json
{"event":"args","tab":"abc-123","args":{"key":"value"}}
```

### Host events

An app that lists event types in its manifest's `events` (or `"*"` for all) receives each such event as it happens, wherever it comes from — any tab, any window:

```json
{"event":"host","type":"programStatus","sourceTab":"2047bb3e-…","time":"2026-10-09T00:46:01.349Z","payload":{"state":"blocked","kind":"question","app":"claude-code","message":"…","surfaceID":"946A3A88-…"}}
```

`sourceTab` is the Deepscape tab the event came from (absent when there is none) — not one of the app's own tabs. `time` is when it happened, in ISO 8601 with milliseconds. `payload` holds strings only, and leaves out values that weren't given. Events are delivered only while the app runs, which is while one of its tabs is open; there is no replay of earlier ones.

| Type            | When | Payload |
|-----------------|------|---------|
| `notification`  | A notification reached a tab — from a terminal, a web page or Deepscape itself. One the notification settings suppress (from the tab in view) isn't sent. | `title`, `body`, `surfaceID`, and when given, `tag` and `category`; for a web `Notification`, also `notificationId` and, when given, `icon` and `silent`. |
| `dialog`        | A web page opened an `alert`, `confirm` or `prompt` in a tab other than the one in view. | — |
| `programStatus` | A terminal program sent a program status report (OSC 7501). Every report is sent, whatever its state. | `state` (`idle`, `working`, `done`, `blocked`, `error`, `clear`), `surfaceID`, `pwd` (the terminal’s working directory, when known), and when sent: `kind` (`permission`, `question`, `auth`), `progress` (0–100), `id`, `app`, `title`, `message`. |

In Go, `pluginkit.Hooks.OnHostEvent` receives them as `pluginkit.HostEvent`. `app/event-listener` subscribes to every type and shows them as a log.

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

An app whose manifest declares `wallpaperMode` can fill the area behind a window's toolbars, chosen under **Personalize… → Wallpaper** (saved as the window's `personalize.background.wallpaper`; see [Configuration Files](../user/technical/config-file-format.md#personalization)). The dialog shows the app's `properties`, just as a tab's **Edit…** dialog does, and applies changes live.

A wallpaper runs like a tab. Each top-level pane of the window loads its own copy of the page, under a tab UUID of its own, and every copy gets the `args` event when the settings change and `close` when it goes away. The differences:

- **It fills any size.** The toolbar strip may be long and thin, and the page can measure zero wide or tall, for instance before it is first laid out. The page must lay out for all of these without failing.
- **It takes no clicks.** The tab bar above it receives them. Mouse moves may still reach the page.
- **It knows it's a wallpaper.** `window.deepscape.wallpaperMode` is `true` before the page's scripts run, so the page can leave out anything interactive.
- **Part of it is hidden.** The page reaches a little past the toolbar strip, under the window's content, so the fill has no seam. `window.deepscape.wallpaperInsets` (`{ top, right, bottom, left }`, in points) and the CSS variables `--deepscape-wallpaper-inset-top`, `-right`, `-bottom` and `-left` give how far on each side; they change if the toolbar moves to another edge. Pad by them to keep content in view.
- **It follows the window's theme.** The page's `prefers-color-scheme` matches the window's toolbar style and changes live when the window switches between light and dark.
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

A page that links `deepscape://theme.css` with a `<link rel="stylesheet">` element, in any frame, stays current with the theme: when a theme color changes, Deepscape re-fetches the stylesheet in place, with no reload. Read colors through its CSS variables rather than copying them once in a script, so they follow the change.

An app's settings page can use the components Deepscape's own Settings window is built from: load `deepscape://ui/ui.js`, and `deepscape://ui/settings.js` to build the page from a schema. See [UI Components](ui-components.md).

## Hot Reload

Deepscape watches managed plugin binaries for changes. When a binary is recompiled on disk, Deepscape automatically:

1. Terminates the running process
2. Launches a new instance with a fresh port and token
3. Refreshes all connected tabs to point at the new instance

This happens transparently — no manual window close/reopen needed. Binary changes are debounced (500ms) to handle compilers that touch the output file multiple times during a build.

Hot reload only applies to managed instances. External overrides (via `apps`) are not watched.

## Tab title

A tab whose title is automatic — not set in its config or its **Edit…** dialog — shows the page's title (`document.title`) once it has one, and follows it as it changes, as a browser tab does. Until then, and for a page without a title, it shows the app's name.

## Links and pop-ups

An app's page behaves like a page in a browser tab. A link it opens with `target="_blank"`, a middle- or ⌘-click, and the link context menu's **Open Link in New Window** open a new tab or window, and so does a `window.open()` pop-up. `window.close()` closes the tab, web notifications and JavaScript dialogs reach the tab, and printing opens the PDF in a new window. A plain link to another site opens in a new tab too, so the page stays the app's. The page's own navigations — to its other URLs, or a reload — stay in place.

## Files the user picks

An app's page can show native open and save dialogs with the [File System Access
API](file-system-access-api.md), and ask `window.deepscape.getPathForFile(handle)` for a picked file's path to
pass to the app. The bundled `draw` and `notes` apps save that path as the tab's `file` arg, so the tab
opens the same file next time; Go apps can get this from `app/pluginkit/document`.

## Driving other panes

An app's page can load pages — including sites it can't embed in an `<iframe>` — and other app views into panes of their own, with `<a target="name">` links and `window.open(url, "name", features)`. The first open under a name creates the pane (as a tab, a split beside the app, or a window), and later opens reuse it; the name is saved, so it survives relaunches and moving the pane. A `deepscape://app/<name>/?<args>` URL opens an app view. See [Named Targets](named-targets.md).

The bundled `file-browser` app works this way. Opening a file calls `window.open("deepscape://app/preview/?file=<path>", "preview", "x-deepscape-split=right")`, so the first file splits a preview pane off beside the list, and later files load into that same pane. Its list is a `<ds-nav-list>` (see [UI Components](ui-components.md#navigable-list)), as are the hackernews and git-diff apps' lists.

## Custom Find

Find (Cmd+F) searches a page's visible text and highlights every match in the search match colors from Settings, the current one in the active match color. Plugin apps with structured data can provide their own Find implementation for domain-specific search.

Define `window.deepscapeFindProvider` on the app's page (e.g. in a module that runs at import time):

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

Deepscape looks for the provider each time the Find bar searches or steps, so it can be defined at any point before the user searches. Pages without it get the built-in text search. The provider applies only to plugin app pages; a website in a browser tab always gets the built-in search.

## Configuration

See [Configuration Files](../user/technical/config-file-format.md) for the `app`, `args`, and `apps` fields. For developing a plugin app, the `apps` override lets you point Deepscape at a manually-launched instance:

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

Next: [File System Access API](file-system-access-api.md)
