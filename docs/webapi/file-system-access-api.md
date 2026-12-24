# File System Access API

The [File System Access API](https://developer.mozilla.org/en-US/docs/Web/API/File_System_API)
(`showOpenFilePicker` / `showSaveFilePicker`) is a Chromium feature that WebKit
does not implement — in a stock `WKWebView`, `window.showOpenFilePicker` is
`undefined` and nothing happens when a page calls it.

Deepscape polyfills it with a JavaScript shim that forwards to native macOS
`NSOpenPanel` / `NSSavePanel` dialogs, so pages can open and save real files on
disk. This is implemented in `Deepscape/FileSystemAPIBridge.swift`.

## What's supported

- `window.showOpenFilePicker(options)` → `Promise<FileSystemFileHandle[]>`
- `window.showSaveFilePicker(options)` → `Promise<FileSystemFileHandle>`
- `FileSystemFileHandle`
  - `kind` (`'file'`), `name`
  - `getFile()` → `File`
  - `createWritable({ keepExistingData })` → `FileSystemWritableFileStream`
  - `queryPermission({ mode })` / `requestPermission({ mode })` — report and
    request the handle's real permission state (see **Permissions** below)
  - `isSameEntry(other)`
- `FileSystemWritableFileStream`
  - `write(data)` where `data` is a string, `Blob`, `ArrayBuffer`, typed array,
    or a `{ type: 'write' | 'seek' | 'truncate', ... }` params object
  - `seek(position)`, `truncate(size)`
  - `close()` — commits the buffered contents to disk (atomic write)
  - `abort()`

The picker option shapes (`multiple`, `excludeAcceptAllOption`, `suggestedName`,
and `types` with an `accept` MIME→extension map) follow the standard API. The
`accept` extensions are mapped to macOS `UTType`s to filter the panel.

Availability:

- **Secure contexts only** — HTTPS, `file:`, `deepscape:`, and `http:` on loopback
  hosts (`localhost`, `127.0.0.1`, `::1`). Plaintext `http:` pages get nothing.
- **The main frame, and same-origin nested iframes.** Cross-origin iframes (ads,
  trackers, third-party embeds) cannot open native file dialogs.
- **A user gesture is required.** A picker called without transient user
  activation (e.g. on page load or from a timer) rejects with a `DOMException`
  named `SecurityError`, matching the standard API.
- **Protected locations are off-limits.** Reads and writes to `/Applications`,
  `~/Library`, `~/Applications`, and any dotfile or dot-directory at the top of
  the home directory (`~/.ssh`, `~/.zshrc`, …) are rejected even if the user
  selects them in the panel. This is a best-effort subset of Chromium's blocklist.

The secure-context, iframe, and protected-location rules are enforced natively, not
just in the injected script, so a compromised page cannot bypass them; the
user-gesture check is enforced in the injected script only. The polyfill installs only when the native API is
absent, so it is inert in any future WebKit that ships the real thing.

## Permissions

Following the standard API, read and write access are separate:

- A handle from **`showOpenFilePicker`** is **read-only**. `getFile()` works, but
  the first attempt to write it triggers a native confirmation dialog.
- A handle from **`showSaveFilePicker`** is **writable** — the user already chose
  where to save, so no extra prompt is shown.

`createWritable()` implicitly requests write permission: on a read-only handle it
shows an "Allow editing …?" dialog, and if the user declines it rejects with a
`DOMException` named `NotAllowedError`. `requestPermission({ mode: 'readwrite' })`
triggers the same dialog explicitly; `queryPermission({ mode: 'readwrite' })`
returns `'granted'` once authorized and `'prompt'` before then. A granted upgrade
lasts for the handle's lifetime (the tab), so subsequent writes do not re-prompt.

The native `write` handler enforces this regardless of the JS layer: a write to a
handle that has not been authorized is rejected, so a page cannot bypass the
prompt by patching the injected script.

## The file's path, for plugin apps

As in the standard API, a page learns a picked file's name but not where it is. A [plugin
app](plugin-apps.md)'s own page can ask: `window.deepscape.getPathForFile(handle)` returns the full
path of a file a picker returned, or `null` for anything else. The page can pass the path to the app,
which reads and writes the file itself and can save the path as one of the tab's args. That lets a
file picked in one session be used in the next, which a handle can't.

```js
const handle = await window.showSaveFilePicker({ suggestedName: 'drawing.svg' });
const path = window.deepscape.getPathForFile(handle);  // "/Users/me/project/drawing.svg"
```

Pages the app embeds in frames, and other sites, don't have the function.

## What's not supported

- **`showDirectoryPicker`** — intentionally left `undefined` so feature detection
  falls back cleanly.
- **Persistence across restarts** — handles are backed by an in-memory
  id→URL map that lives for the tab's lifetime. There are no security-scoped
  bookmarks, so a handle obtained in one session cannot be reused after an app
  restart.
- **In-place streaming to disk** — writes are buffered in memory and flushed as a
  single atomic write on `close()`. Very large files are held in memory until
  then.

## Examples

Open a file and read it:

```js
const [handle] = await window.showOpenFilePicker();
const file = await handle.getFile();
const text = await file.text();
```

Save text to a new file:

```js
const handle = await window.showSaveFilePicker({ suggestedName: 'notes.txt' });
const writable = await handle.createWritable();
await writable.write('hello from Deepscape');
await writable.close();
```

Restrict the picker to certain file types:

```js
const [handle] = await window.showOpenFilePicker({
  types: [{ description: 'Images', accept: { 'image/*': ['.png', '.jpg'] } }],
  excludeAcceptAllOption: true,
});
```

Cancelling a picker rejects the promise with a `DOMException` named `AbortError`,
matching the standard behavior.

## Implementation notes

- The native side (`FileSystemAPIBridge`) is a `WKScriptMessageHandlerWithReply`
  registered under the message-handler name `fileSystemAPI`, following the same
  pattern as `DeepscapeBridge`.
- File bytes cross the JS↔native boundary as base64 (chunked on both sides to
  avoid call-stack limits on large files).
- Panels are presented as sheets on the tab's window when available.
- No extra entitlements are required: the macOS sandbox grants read access to
  files chosen via `NSOpenPanel` and write access to files chosen via
  `NSSavePanel` (powerbox), for the lifetime of the process.

Next: [Notifications API](notifications-api.md)
