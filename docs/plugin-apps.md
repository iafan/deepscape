# Plugin Apps

A Deepscape plugin app is any executable that serves rendered content to Deepscape's WebView tabs via HTTP. Plugin apps enable custom file rendering, live previews, and interactive tools that go beyond what a plain browser tab can do.

## How It Works

1. Deepscape discovers the app from a `manifest.json` file
2. Deepscape assigns a port and security token, then launches the app with `--port` and `--token` flags
3. The app starts an HTTP server on the assigned port
4. The app prints `{"status":"ready"}` to stdout when listening
5. Deepscape navigates a WebView to `http://127.0.0.1:<port>/<token>/<tab-uuid>/?<args>`
6. The app serves HTML content, handles multiple tab sessions, and manages its own hot-reload

## App Discovery

Plugin apps are installed as directories containing a `manifest.json` and the executable:

```
~/.deepscape/apps/
  preview/
    manifest.json
    ds-preview
```

Per-project apps override global apps with the same name:

```
my-project/.deepscape/apps/
  my-custom-app/
    manifest.json
    my-app
```

### Manifest Format

```json
{
    "name": "preview",
    "command": "./ds-preview"
}
```

| Field     | Type   | Description |
|-----------|--------|-------------|
| `name`    | string | App name (must match the directory name) |
| `command` | string | Path to the executable, relative to the manifest directory |

## Lifecycle Protocol

Apps communicate with Deepscape via JSON lines on stdout.

### Startup

When launched, the app receives:
- `--port <N>` — the port to listen on (must use exactly this port)
- `--token <T>` — 8-character base36 security token

The app must:
1. Start an HTTP server on the assigned port
2. Print `{"status":"ready"}` to stdout once listening
3. Validate the token on every request (first path segment must match)

### Stdout Events

**Global events** (app lifecycle):
```json
{"status":"ready"}
{"status":"idle"}
{"status":"error","message":"failed to start: port 9100 in use"}
```

**Tab-scoped events** (include a tab UUID):
```json
{"status":"error","tab":"ABC-123","message":"file not found: /path/to/file.md"}
```

### Idle Reporting

Apps are responsible for tracking their own active sessions (typically via SSE connections). When the last session disconnects, the app must print `{"status":"idle"}` to stdout. Deepscape will then terminate the app after a short grace period. If a new session connects during the grace period, Deepscape cancels the termination.

This design means Deepscape doesn't need to track which tabs are connected to which apps — the app itself is the authority on whether it's actively serving content.

### Shutdown

Deepscape terminates the app process when it reports idle (after a short grace period). The app should handle `SIGTERM` gracefully.

## URL Structure

```
http://127.0.0.1:<port>/<token>/<tab-uuid>/?<args>
```

- **port** — assigned by Deepscape via `--port`
- **token** — security token, first path segment; return 404 on mismatch
- **tab-uuid** — unique identifier for each tab session
- **args** — query parameters from the tab's `args` config field

The trailing slash after the UUID is required — it ensures the browser resolves relative paths (images, CSS, JS) correctly.

### Security

The token prevents other local processes from accessing app content. Apps **must** return 404 for any request where the first path segment doesn't match the token. All static resource paths in HTML/CSS must be relative, since the app operates under an arbitrary root path.

## Environment Variables

Managed apps receive these environment variables when launched:

| Variable       | Description |
|----------------|-------------|
| `DS_PATH`      | Project directory path (if available) |
| `DS_FOLDER_ID` | 8-character project identifier |

Note: Apps must not rely on the current working directory — it is undefined. Resolve bundled assets relative to the executable path.

## Shared Instance Model

Deepscape runs **one process per resolved executable path**. Multiple tabs using the same app share a single process:

1. Each tab navigates to `/<token>/<tab-uuid>/?<args>` on the shared instance
2. The app manages per-session state keyed by tab UUID
3. The app tracks active sessions (via SSE connections or similar)
4. When the last session disconnects, the app reports `{"status":"idle"}`
5. Deepscape terminates the process after a short grace period

## Nestable Apps via `deepscape://`

Apps can embed other apps in iframes using the `deepscape://` URL scheme:

```html
<iframe src="deepscape://preview/SESSION-ID?file=README.md"></iframe>
```

Deepscape's WebView intercepts this and redirects to the resolved HTTP URL, automatically injecting the token. The embedding app never needs to know the token or port.

## Config Examples

### Managed mode (Deepscape launches the app)

```json
{
    "tabs": [
        { "title": "README", "app": "preview", "args": { "file": "../README.md" } },
        { "title": "API Docs", "app": "preview", "args": { "file": "../docs/api.md" } }
    ]
}
```

### External mode (connect to a running instance)

Useful for developing a plugin app with a debugger:

```json
{
    "apps": {
        "preview": { "url": "http://localhost:9100/devtoken1" }
    },
    "tabs": [
        { "title": "README", "app": "preview", "args": { "file": "../README.md" } }
    ]
}
```

Start the app manually: `ds-preview --port 9100 --token devtoken1`

## Building a Plugin App

A minimal plugin app in any language needs to:

1. Parse `--port` and `--token` CLI flags
2. Start an HTTP server on the assigned port
3. Print `{"status":"ready"}` to stdout
4. Route requests under `/<token>/<uuid>/` to per-session handlers
5. Validate the token on every request
6. Track active sessions (e.g., via SSE connection count)
7. Print `{"status":"idle"}` when the last session disconnects

### Recommended Endpoints

For each session (under `/<token>/<uuid>/`):

| Path | Description |
|------|-------------|
| `/` | Full HTML page with rendered content |
| `/raw` | Rendered HTML fragment (for hot-reload without full page refresh) |
| `/events` | SSE stream for push notifications (e.g., file change → reload) |
| `/static/<path>` | Serve sibling files (images, CSS) relative to the source file |

From the page's HTML/JS, these are just relative paths: `raw`, `events`, `static/img.png`.

### Hot-Reload Pattern

1. Watch the source file for changes (e.g., via fsnotify/kqueue)
2. On change, re-render and push an SSE event: `event: reload\ndata: {}\n\n`
3. Client JS fetches the `raw` endpoint, replaces content, preserves scroll position
