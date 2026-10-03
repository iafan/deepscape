---
website-description: Web APIs that Deepscape adds to browser tabs where WebKit doesn't provide them.
---

# Web API Extensions

Deepscape's browser tabs run on WebKit (`WKWebView`). Beyond the standard web
platform WebKit provides, Deepscape injects a few extra JavaScript APIs so that
pages behave more like they would in a native app or a Chromium-based browser.

Each API is documented separately:

| API | Availability | Description |
|-----|--------------|-------------|
| [File System Access API](webapi/file-system-access-api.md) | All pages | `showOpenFilePicker` / `showSaveFilePicker`, backed by native macOS open/save panels. Polyfills the Chromium API that WebKit does not ship. |
| [Notifications API](webapi/notifications-api.md) | Secure contexts, per-origin consent | `window.Notification`, backed by tab highlighting and the macOS Notification Center. Polyfills the Web Notifications API that WKWebView does not ship. |
| [Deepscape Bridge](webapi/deepscape-bridge.md) | `deepscape://` pages | `window.deepscape` — read/write app settings and open the native color picker. |
| [UI Components](webapi/ui-components.md) | Pages inside Deepscape that load `deepscape://ui/ui.js` | The themed controls and layout of Deepscape's Settings window, and `dsRenderSettings()`, which builds a settings page from a schema, with app-defined custom controls. |
| [Printing](webapi/printing.md) | All pages | `window.print()` and ⌘P render the page to a PDF sized to its `@page` and open it. WKWebView's built-in `window.print()` is a no-op. |
| [Named Targets](webapi/named-targets.md) | All pages (`window.open` and placement: plugin, `deepscape://` and `file:` pages) | `<a target="name">` and `window.open(url, "name")` load into a saved, named pane — a tab, split pane or window — that the page's later opens reuse. |
| [App-Owned Surfaces](webapi/owned-surfaces.md) | Plugin app pages that declare `surfaces` | `window.deepscape.surfaces` — open background browser panes, script them with the app's content scripts, and receive their events. |
