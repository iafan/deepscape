---
website-description: The options in the Settings window.
---

# Settings Window

Open Settings with **Cmd+,** (or via the app menu). If a Settings page is already open in any window, it's brought to the front instead of opening another window. The Defaults tab contains:

- **Compact toolbar by default** — new windows use the compact toolbar style.
- **Dim tabs on inactive windows** — when enabled (default), the tab bar on unfocused windows is rendered at reduced opacity.
- **Highlight active tab in focused window** — when enabled, the selected tab in the focused window uses a colored highlight instead of the default white capsule.
- **Animate tab selection** — when enabled (default), the highlight slides between tabs as the selection changes; when off, it switches instantly.
- **Animate highlighted tabs** — when enabled (default), tabs that need attention get a light-flick that sweeps their outline periodically; when off, the outline stays static.
- **Highlight color** — the color used for the active tab highlight (only effective when the above toggle is on).
- **Default window geometry** — X, Y, Width, and Height percentages (relative to the screen) applied to windows that are not opened from a configuration file. The defaults are X 25%, Y 25%, Width 50%, Height 50%.
- **Window inset** — shrinks each window by this many points on all sides. The default of 1 pt gives flush tiling.
- **Top edge glow** — a colored line that lights up along the window's top edge when you hover the drag strip. Seeing the glow means you can drag the window from there, even though it has no title bar. **None** disables it, **Simple** shows it at full strength while hovering, and **Proximity-based** (default) fades it in as the pointer nears the very top edge.
- **Detached window size** — the size of the focused window created when detaching a tab with 􀪗 Enter, as a percentage of the screen. Default is 95%.
- **Block ads and trackers** — when enabled (default), browser tabs filter ads, trackers, and cosmetic clutter using the filter lists in `~/.deepscape/adblock-rules` (see [Ad Blocking](ad-blocking.md)). Toggling this does **not** reload your open tabs: each affected tab shows a small "reload to apply" notice below its URL bar, with a Reload button — or just reload the page yourself (⌘R / context menu) and the notice clears.
- **Unwrap tracking URLs** — when enabled (default), a link-wrapper URL is followed straight to its real destination, skipping the redirector and the click it would log. Currently unwraps Google's `www.google.com/url?q=…` links (used in Search results, Calendar, and Docs) — so, for example, a calendar's Google-wrapped Zoom link opens the Zoom URL directly (and can then hand off to the app via **Open app links silently**). More wrappers may be added over time.
- **Show link address on hover** — when enabled (default), pointing at (or keyboard-focusing) a link in a browser tab, or holding **⌘** over one in a terminal, shows its destination in a small bar at the pane's bottom-left corner, like the status bar in Safari or Chrome. A long address is truncated at first; keep the pointer on the same link for about a second and a half and the bar widens to the full pane, staying wide until it closes. In a browser tab, it takes effect on newly loaded pages; in a terminal, immediately.
- **Press Tab to highlight each item** — off by default. When enabled, the Tab key in a browser tab moves focus through links and buttons as well as form fields, like Chrome. When off, Tab visits only form fields and Option-Tab reaches everything. Takes effect immediately, including on open tabs.
- **Keep Tab inside the browser tab** — on by default. Tab and Shift-Tab cycle focus within a browser tab: past the last item on the page, focus moves to the URL bar's address field (when the bar is shown) and then wraps back to the start of the page — Shift-Tab goes the other way. When off, tabbing past the page's last item leaves the tab for the next control in the window.
- **Open app links silently** — some web links exist only to bounce the browser to another app: a Slack `…/archives/…` URL redirects to `slack:`, a Zoom join URL to `zoommtg:`, and so on. Opening one normally flashes a throwaway web page and then an "Open in <app>?" prompt. List URL substrings here — **one per line** (e.g. `slack.com/archives`, `zoom.us/j`) — and any matching link is loaded off-screen first; if it redirects to an app, that app opens directly with no page and no prompt. A matching link that turns out **not** to redirect simply opens as a normal tab. Leave this empty to disable the behavior.
- **Stop waiting when the URL contains** — one URL substring per line. While a matched link loads off-screen, if it reaches a URL containing any of these, Deepscape stops waiting and opens it as a tab immediately — a signal that no app handoff is coming. For example, `slack.com/?redir=` is where Slack sends an unauthenticated user, so listing it shows the sign-in tab right away instead of waiting out the timeout below. Leave empty to always wait the full time.
- **Redirect wait time** — how long (1–10 seconds, default 3) to load a matched link off-screen, waiting for it to hand off to an app, before giving up and opening it as a normal tab. A matched link that doesn't hand off (e.g. you're signed out and it shows a web page) appears after this wait, so lower it if that feels slow — or raise it if an app handoff needs more time.

## Debug

- **Downgrade microphone audio processing** — off by default. **EXPERIMENTAL.** Turns off the browser's built-in echo cancellation and noise suppression for microphone capture. Try this option if you hear any audio glitches in video calls (e.g. a buzz over Bluetooth headphones). Applies to **newly opened tabs**.

## Register as Default Browser

The **Deepscape ▸ Register as Default Browser…** menu item (just below **Settings…**) asks macOS to make Deepscape the default handler for `http` and `https` links. macOS shows its own confirmation prompt — the choice can't be set silently — and once confirmed, web links opened from other apps (Mail, Slack, Messages, Finder, etc.) open as a new tab in Deepscape's front window, or in a new browser window if none is open. Deepscape is also offered as an alternate opener for local HTML files.
