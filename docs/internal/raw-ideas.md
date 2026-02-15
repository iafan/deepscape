# Raw Ideas

[] each window (when configured) can get a unique port which it can feed through to the app in question (for example, to run ttyd, or dev servers like vite, or something else) to ensure no port clashes. This will allow to create apps that start some server when the window is initialized, and the URL is constructed dynamically with the unique port in mind.

# Other

## High-value, low-complexity

1. **Auto-reload / file watcher** — For the "previewing apps you're building" use case: watch a directory or poll the URL, then auto-refresh. Huge for local dev workflows where you have `ds` showing your app alongside your editor.

2. **Keyboard shortcuts for tab switching** — Cmd+1/2/3 to jump between tabs, Cmd+W to close a tab. Expected behavior for anything with tabs.

3. **URL bar / quick-navigate** — A transient, Spotlight-style address bar (e.g. Cmd+L) that appears on demand and disappears after navigation. Keeps the minimal aesthetic but lets you navigate without the context menu.

4. **Per-tab auto-refresh interval** — Config option like `"refreshInterval": 30` (seconds). Perfect for dashboards and monitoring pages that don't auto-update themselves.

5. **Multiple config profiles via subfolders** — e.g. `.deepscape/streaming.json`, `.deepscape/monitoring.json`, invoked with `ds streaming`. Lets a single project have several window setups.

## Medium effort, strong payoff

6. **Picture-in-Picture mode** — Since this is already used for video streaming, native PiP support (a small floating video player) would be a killer feature over regular browsers.

7. **User agent / custom headers per config** — Useful for dev previews (mobile UA), internal tools behind auth proxies, or APIs that check headers. A `"userAgent"` or `"headers"` field in config.

8. **CSS injection** — A `"customCSS"` field (string or file path) to inject styles into every page. Hide cookie banners, remove sidebar clutter, apply dark mode to pages that don't support it. Fits the "focused view" concept perfectly.

9. **JavaScript injection** — Similar: `"customJS"` for automating login flows, hiding UI elements, or adding behavior to pages. Power-user feature.

10. **Global hotkey to show/hide** — Register a system-wide shortcut (e.g. Hyper+D) to toggle Deepscape windows. Great for the always-on-top dashboard workflow — peek at it, then dismiss.

## Bigger bets

11. **Split view / tiling within a window** — Show two tabs side-by-side in one window. Useful for docs + preview, or two dashboards. Aligns with the "focused workspace" concept.

12. **Session persistence** — Remember open windows, tabs, positions, and sizes across app restarts. Currently everything is driven by config files, but ad-hoc windows opened via the UI are lost.

13. **Menubar/tray mode** — An option to live in the macOS menu bar instead of (or in addition to) the Dock. Click the menu bar icon to show/hide. Feels natural for a utility-style app.

14. **Drag-and-drop tab reordering** — Quality-of-life for anyone with 3+ tabs.

15. **Notification badge on tab** — Show a dot or count on tabs that have updated content (via title change or MutationObserver). Useful for chat tools, alert dashboards, etc.
