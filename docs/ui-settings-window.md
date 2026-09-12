# Settings Window

Open Settings with **Cmd+,** (or via the app menu). The Defaults tab contains:

- **Compact toolbar by default** — new windows use the compact toolbar style.
- **Dim tabs on inactive windows** — when enabled (default), the tab bar on unfocused windows is rendered at reduced opacity.
- **Highlight active tab in focused window** — when enabled, the selected tab in the focused window uses a colored highlight instead of the default white capsule.
- **Animate tab selection** — when enabled (default), the highlight slides between tabs as the selection changes; when off, it switches instantly.
- **Animate highlighted tabs** — when enabled (default), tabs that need attention get a light-flick that sweeps their outline periodically; when off, the outline stays static.
- **Highlight color** — the color used for the active tab highlight (only effective when the above toggle is on).
- **Default window geometry** — X, Y, Width, and Height percentages (relative to the screen) applied to windows that are not opened from a configuration file. The defaults are X 25%, Y 25%, Width 50%, Height 50%.
- **Window inset** — shrinks each window by this many points on all sides. The default of 1 pt gives flush tiling.
- **Top edge glow** — a colored line that lights up along the window's top edge when you hover the drag strip. Seeing the glow means you can drag the window from there, even though it has no title bar. **None** disables it, **Simple** shows it at full strength while hovering, and **Proximity-based** (default) fades it in as the pointer nears the very top edge.
- **Expanded window size** — the size of the focused window created when detaching a tab with ⌘⌥Enter, as a percentage of the screen. Default is 95%.
- **Block ads and trackers** — when enabled (default), browser tabs filter ads, trackers, and cosmetic clutter using the filter lists in `~/.deepscape/adblock-rules` (see [Ad Blocking](ad-blocking.md)). Toggling this does **not** reload your open tabs: each affected tab shows a small "reload to apply" notice below its URL bar, with a Reload button — or just reload the page yourself (⌘R / context menu) and the notice clears.

## Register as Default Browser

The **Deepscape ▸ Register as Default Browser…** menu item (just below **Settings…**) asks macOS to make Deepscape the default handler for `http` and `https` links. macOS shows its own confirmation prompt — the choice can't be set silently — and once confirmed, web links opened from other apps (Mail, Slack, Messages, Finder, etc.) open as a new tab in Deepscape's front window, or in a new browser window if none is open. Deepscape is also offered as an alternate opener for local HTML files.
