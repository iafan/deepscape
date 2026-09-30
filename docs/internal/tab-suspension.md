# Tab suspension

Every browser and app (plugin) tab keeps its `WKWebView` — and its own web content process — for
the life of the tab. Left alone, a heavy session can push macOS into jetsam, which kills the shared
WebKit GPU process and freezes every web view at once (a 2026-09-11 incident: a Meet call lost its
screen share and audio while an idle Notion tab held 3 GB and kept growing). Deepscape sheds web
content processes itself, hidden tabs first, before the kernel has to.

## Building blocks

- A web tab's registered view is its `WebHostView`, which lives as long as the tab and holds
  either the page (the `WebViewContainer`) or the open card. Suspend and recycle tear the page
  down inside it; the host itself is never replaced.
- **Recycle** (`TabViewStore.recycleView`, ⌘⌃R) tears a tab's web view and process down and
  builds a new page in the same host. Unlike Reload, it returns the process's memory.
- **Suspend** (`TabViewStore.suspendView`, Control-alternate of Close Tab) tears it down and
  leaves the host showing the open card, `SurfaceLifecycle.suspended` (never reaped), until the
  card is opened (`WindowController.openWaitingTab`, which clears `Tab.suspension`; the page is
  rebuilt on the next sync, in `TabViewStore.syncWebHost`).
- Both work on browser and app tabs and refuse one that is capturing camera or microphone (recycle
  falls back to a reload).
- A browser tab's `interactionState` (scroll, form fields, back/forward list) is stashed in
  `SurfaceRegistry.restoreStates` and applied when its web view is rebuilt. It lives app-wide so a
  suspended tab can move windows, and is dropped when the tab closes or its window does.
- An app tab rebuilds from its current args (`PluginManager.constructTabURL`) instead: its URLs
  embed the plugin instance's port and token, which a restarted binary changes. Teardown ends its
  session with the app through the stdin `close` event, the same as closing it.

## Suspend reasons

`Tab.suspension: TabSuspension?` (ephemeral) says why a tab is suspended. The open card
(`OpenCard`, shared by browser and app tabs) shows its `note` under the URL or title.

| Reason | Set when | Card note |
|---|---|---|
| `.manual` | the user chose Suspend Tab | — |
| `.memoryPressure(freedMB:)` | critical system pressure | "Suspended to free memory (3.1 GB) when the system ran low" |
| `.overLimit(footprintMB:limitMB:)` | a hidden tab exceeded the per-tab limit | "Suspended — the tab used 5.4 GB (limit 5 GB)" |
| `.processTerminated` | a hidden tab's web content process died | "Unloaded by macOS to free memory" |

## MemoryGuard

`MemoryGuard` decides when to suspend without being asked, and does it through the same
`WindowController.suspendSurfaceTab` → `suspendView` path as the menu item.

**Sampling.** Every 10 s it walks every window's web-backed tabs, notes which are on screen, and
reads each one's web content process footprint (`ProcessMetrics.webContentPID` →
`ri_phys_footprint`).

**Eligibility.** A tab is suspended automatically only if it is:

- off screen — not the selected tab of a visible pane in a visible, unminimized, unoccluded window;
- off screen for at least 60 s, so switching away doesn't cost the page;
- not media-active per `SurfaceMediaStateStore` (microphone, camera, audio);
- the only tab in its process — a `window.open` pair sharing one can't be attributed or freed.

**Triggers.**

1. **Critical pressure.** `SystemHealthMonitor` hands each `.critical` event to
   `relievePressure()`, which suspends the largest eligible tab of at least 150 MB, waits 3 s,
   re-reads `kern.memorystatus_vm_pressure_level` (the dispatch source only reports transitions),
   and repeats while it's still critical and tabs remain. `.warning` is ignored: it fires often,
   and WebKit already drops caches on it.
2. **Per-tab limit.** A tab over the limit is suspended if eligible. If it's on screen, the user
   gets one urgent banner per crossing with **Recycle** and **Suspend** actions; the tab re-arms
   after dropping under the limit or going away. Once the user switches away, the eligibility rule
   takes over.
3. **Process terminated.** `webViewWebContentProcessDidTerminate` asks
   `webContentProcessTerminated` first. A hidden tab is suspended rather than reloaded, so a jetsam
   kill doesn't immediately re-inflate memory; a visible one reloads.

## Urgent notifications

The limit warning is about the tab in view, which the pipeline normally suppresses
(`notifications.allowWhenActive`). `TabNotificationOptions.urgent` skips that check in
`ContentView`, still without a tab ring; it doesn't override `notifications.useSystem` or macOS
authorization. `options.category` attaches the `tabMemoryLimit` `UNNotificationCategory`, whose
actions `SystemNotificationForwarder` routes to `MemoryGuard.recycle` / `suspend`, and a fixed
tag keeps repeats from stacking. (Unrelated to `UNNotificationInterruptionLevel.critical`, which
needs an Apple-granted entitlement.)

## Settings

| Key | Default | Controls |
|---|---|---|
| `memory.suspendUnderPressure` | on | trigger 1 |
| `memory.tabLimitEnabled` | on | trigger 2 |
| `memory.tabLimitGB` | 5 | the per-tab limit |

Trigger 3 is always on.

## Logging

`MemoryGuard:` lines in the session log record each suspension (tab, footprint, reason), each limit
warning, and the end of a pressure drain. Read alongside `SystemHealthMonitor`'s pressure lines,
they show cause and effect.

## Not done

- **A shared `WKProcessPool`** — deliberately. It's deprecated and a no-op since macOS 12, and
  WebKit gives each page its own process by design. Merging tabs would need the private
  `_relatedWebView`, which ties their fate together — the opposite of isolating a leaker.
- **Screen share** isn't in the media exemption: a `getDisplayMedia` grant with no audio goes
  unnoticed. Tracking display-capture grants in `WebView` is the likely route.
- **No fallback** for the limit warning when system notifications are off; it is only logged.
- **No tab-strip icon** marks suspended tabs.
