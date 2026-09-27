# Webview memory-based eviction

Status: **Implemented** — manual Suspend/Recycle, automatic suspension under critical memory
pressure, a per-tab memory limit, and suspend-on-crash for hidden tabs · Last updated: 2026-09-27

## Background

Every browser and app (plugin) tab keeps its `WKWebView` — and its own web content process —
resident for the lifetime of the tab. On 2026-09-11, during a Google Meet call (Meet, a shared
window, and Notion all running as Deepscape webviews), an 18 GB machine ran critically low on
memory. macOS jetsam killed the shared WebKit **GPU process**, which froze media encode, audio
and cross-webview compositing at once: remote participants lost the screen share and audio, and
the Notion window stopped repainting. The app's main thread never hung; the failure was entirely
memory-pressure driven. A single idle Notion tab held 3.12 GB and grew every minute.

`SystemHealthMonitor` logs memory-pressure transitions, app footprint, and WebKit helper-process
churn (including GPU-process crashes) to the session log. The rest of this document describes how
Deepscape sheds web content processes before the kernel has to.

## Goals

- Keep a heavy session from driving the system into jetsam: when macOS reports critical pressure,
  free the biggest hidden tabs first, ourselves, rather than letting the kernel pick a victim.
- Bound a single leaking tab (the Notion case) with a user-configurable per-tab memory limit.
- Never disrupt what the user is relying on: a visible tab, a call, audio.
- Make suspension explainable: a tab the app suspended says why, and one keypress brings it back.

## Non-goals

- Fixing a page's own memory growth (Notion leaks in Safari too). We bound the blast radius.
- Hibernating a tab to disk. A woken tab reloads from the network/cache; a browser tab also gets
  its scroll, form fields and back/forward list back through `interactionState`.
- Terminal panes. Only web-backed tabs (browser and app) are suspended.

## Reload vs. recycle vs. suspend

| Action | Process | View | Session state | Memory | Trigger |
|---|---|---|---|---|---|
| **Reload** | reused | reused | untouched | not reclaimed | ⌘R / reload button |
| **Reload from Origin** | reused | reused | untouched | not reclaimed | ⌘⌥R / Option-click reload |
| **Recycle** | torn down + rebuilt | rebuilt fresh | restored (browser) | reclaimed | ⌘⌃R / Control-alternate of Reload |
| **Suspend** | torn down, not rebuilt | open card | restored on wake (browser) | reclaimed | Control-alternate of Close Tab, or automatic |

- **Reload** re-navigates in the same process, so it never returns the process's memory.
- **Recycle** (`TabViewStore.recycleView`) tears the web view and its process down and rebuilds it
  in place.
- **Suspend** (`TabViewStore.suspendView`) does the teardown half of recycle and leaves the tab on
  its open card, marked `SurfaceLifecycle.suspended` (rendered blank, never reaped) until woken.

Both apply to browser and app tabs. A browser tab's `WKWebView.interactionState` is stashed in
`SurfaceRegistry.restoreStates` (app-level, so a suspended tab can move windows) and consumed by
`TabViewStore.makeBrowserView` on rebuild. An app tab is rebuilt from its current args through
`PluginManager.constructTabURL` instead: its URLs embed the plugin instance's port and token,
which change when the binary restarts, so a restored back/forward list could point at a dead
instance.

Tearing an app tab down ends its session with the app (the stdin `close` event, sent by
`AppPage.close`), exactly as closing it does; waking it starts a fresh session with the tab's
args. An app derives its per-tab state from the args (`pluginkit.ArgsStore`), so nothing is lost.
There is deliberately no separate "suspend" event.

Both refuse a tab that is capturing camera or microphone — recycle falls back to a plain reload,
suspend does nothing — so a manual action never drops a call.

## Suspend reasons and the open card

`Tab.suspension: TabSuspension?` (ephemeral, not serialized) records why a tab is suspended:

| Reason | Set by | Card note |
|---|---|---|
| `.manual` | Suspend Tab | none — the user did it |
| `.memoryPressure(freedMB:)` | critical system pressure | "Suspended to free memory (3.1 GB) when the system ran low" |
| `.overLimit(footprintMB:limitMB:)` | per-tab limit, while hidden | "Suspended — the tab used 5.4 GB (limit 5 GB)" |
| `.processTerminated` | its web content process died while hidden | "Unloaded by macOS to free memory" |

The card (`OpenCard`, shared by browser and app tabs) shows the tab's URL or title, the note on a
second line, and the Enter badge. Opening it wakes the tab.

## Eligibility

`MemoryGuard` suspends a tab automatically only when all hold:

- It is a browser or app tab with a live web view, hosted by some window. Toolbar wallpapers are
  not tabs and are never considered.
- It is **not on screen**: not the selected tab of a visible pane in a visible, unminimized,
  unoccluded window.
- It has not been on screen within the **grace window** (60 s), so switching away from a tab
  doesn't immediately cost it.
- It is not media-active per `SurfaceMediaStateStore` — microphone, camera, or audio playback.
- Its web content process isn't shared with another tab (a `window.open` pair can share one);
  its footprint can't be attributed, and suspending one half frees nothing.

## Triggers

### Critical memory pressure

`SystemHealthMonitor` forwards a `.critical` pressure event to `MemoryGuard.relievePressure()`.
It suspends the largest eligible tab (at least 150 MB), waits 3 s for the kernel to account for
the freed memory, re-reads the current level (`kern.memorystatus_vm_pressure_level`, since the
dispatch source reports transitions only), and repeats while the level is still critical and
eligible tabs remain.

`.warning` is ignored: it fires often and early, and WebKit's processes already drop caches on
it. Evicting there would mostly cost visible reloads.

Setting: `memory.suspendUnderPressure` (default on).

### Per-tab memory limit

A 10 s poll reads each web-backed tab's web content process footprint
(`ProcessMetrics.webContentPID` → `proc_pid_rusage` `ri_phys_footprint`). A tab above the limit:

- **hidden** (and otherwise eligible): suspended with `.overLimit`.
- **visible**: gets an urgent system notification, "Tab is using 5.4 GB", with **Recycle** and
  **Suspend** actions. It is sent once per crossing; the tab re-arms after it drops back under the
  limit or is recycled/suspended. If the user switches away and the tab stays over the limit, the
  hidden rule suspends it after the grace window.

Settings: `memory.tabLimitEnabled` (default on), `memory.tabLimitGB` (default 5).

### Web content process terminated

`webViewWebContentProcessDidTerminate` asks `MemoryGuard` first. For a tab that isn't on screen
the process is already gone, so reloading it immediately would re-inflate memory while the system
is under pressure: the tab is suspended with `.processTerminated` and reloads only when woken. A
visible tab reloads at once, as before.

## Urgent notifications

The memory-limit warning targets the tab the user is looking at, which the notification pipeline
normally suppresses (`notifications.allowWhenActive`). `TabNotificationOptions.urgent` skips that
active-tab check; the banner is still posted without a tab ring. It does **not** override
`notifications.useSystem` or the macOS authorization — those are the user's explicit choices about
system banners. `TabNotificationOptions.category` attaches a `UNNotificationCategory`
(`tabMemoryLimit`) whose action buttons `SystemNotificationForwarder` routes back to
`MemoryGuard`. The warning uses a fixed tag per tab, so a repeat replaces the previous banner.

This is unrelated to `UNNotificationInterruptionLevel.critical`, which needs an Apple-granted
entitlement.

## Telemetry

All through `sessionLog`, prefixed `MemoryGuard:` — each suspension with reason and footprint,
each pressure drain step with the level before/after, and each limit warning. They pair with the
`SystemHealthMonitor` pressure lines to show cause → action → effect.

## Rejected

- **A shared `WKProcessPool`.** Deprecated since macOS 12; every web view already shares one pool,
  and WebKit gives each page its own process by design (Safari does too). Merging tabs would need
  the private `_relatedWebView`, which couples their fate — the opposite of isolating a leaker.
- **Reacting to `.warning`.** See above.
- **A policy class separate from the trigger logic.** `MemoryGuard` is small enough to hold both.

## Open

- **Screen-share detection** for the media exemption. Camera/mic/audio are covered; a
  `getDisplayMedia` grant with no audio isn't. Tracking our own display-capture grants in
  `WebView` is the likely route.
- **An in-pane fallback** for the limit warning when system notifications are off or unauthorized
  (a thin bar with Recycle / Suspend, like the auth-challenge overlay). Today the warning is logged
  only.
- **A tab-strip icon** for suspended tabs, next to the media-activity icons.
