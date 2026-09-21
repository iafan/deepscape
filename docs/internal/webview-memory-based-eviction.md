# Webview memory-based eviction

Status: **Manual save/restore shipped; pressure-driven eviction still proposed** · Last updated: 2026-09-11

## Background

Deepscape keeps **every** browser tab's `WKWebView` resident for the lifetime of the tab.
There is no discard/suspend path, so a long-lived window accumulates dozens of live web
content processes. On 2026-09-11, during a Google Meet call (Meet, a shared window, and
Notion all running as Deepscape webviews), the machine — 18 GB — ran critically low on
memory. macOS jetsam went on a killing spree and took down the shared WebKit **GPU process**,
which froze media encode + audio + cross-webview compositing at once: remote participants lost
the screen share and audio, and the Notion window stopped repainting. The app's main thread
never hung; the failure was entirely memory-pressure driven.

Contributing factors observed:

- A single idle **Notion** tab held **3.12 GB** and grew every minute.
- Same-origin tabs run in **separate** web content processes (each webview gets a fresh
  `WKWebViewConfiguration()` with no shared `WKProcessPool`), so per-origin overhead is
  duplicated (`WebView.swift:createWebView`).
- Nothing sheds memory when the system is under pressure.

`SystemHealthMonitor` (added alongside this doc) now logs memory-pressure transitions, app
footprint, and WebKit helper-process churn (including GPU-process crashes) to
`~/.deepscape/session.log`. This document proposes the actual mitigation: **evict background
webviews under memory pressure and restore them on demand.**

## Goals

- Cap Deepscape's resident memory so a heavy call/session can't drive the system into jetsam.
- Reclaim the biggest offenders (idle, backgrounded, memory-hungry tabs like Notion) first.
- Make eviction **invisible**: a restored tab looks and behaves as if it was never gone —
  same URL, scroll position, form state, and back/forward history.
- Never disrupt anything the user is actively relying on (a visible tab, a call, audio).

## Non-goals

- Reducing an individual page's own memory growth (that's the page's bug; Notion leaks in
  Safari too). We bound the blast radius, we don't fix Notion.
- A full tab-hibernation-to-disk system. Restore re-loads the page from the network/cache,
  not from a serialized DOM snapshot.
- Terminal panes / non-web surfaces. This is browser-webview only.

## Existing building blocks

- **`SurfaceRegistry`** already tears down and recreates a surface's view on demand
  ("sweeping expired surface(s)", "recreating view"), and `TabViewStore.view(for:)` rebuilds a
  browser webview from its `Surface` when needed. Eviction is largely *forcing* this teardown
  early and remembering enough to restore.
- **`SurfaceRegistry.SurfaceLifecycle`** (open / suspended / closed / orphaned) is now the
  single source of truth for a surface's state beyond "live and referenced" — it replaced the
  parallel `closedSurfaceIDs` / `suspendedSurfaceIDs` sets and the `eol` stamp map, so the
  states are mutually exclusive by construction. `.suspended` is exactly the placeholder state
  this doc's eviction needs (torn down, indefinite, renders blank so a stale reassert can't
  rebuild it behind the card); `.closed`/`.orphaned` carry the grace-window timestamp for the
  reap sweep. `rendersBlank(_:)`, `markSuspended(_:)`, and `wake(_:)` are the entry points.
- **`interactionState` save/restore is shipped.** `TabViewStore.pendingRestoreState` stashes a
  torn-down webview's `WKWebView.interactionState` keyed by surface id; `createView` consumes it
  on rebuild — building the webview with `url: nil` and applying the state instead of loading,
  so the fresh process lands on the same scroll/form/back-forward state. This is the mechanism
  the "Restoration" section below described as a proposal; it now backs the manual Suspend and
  Recycle actions (see **Reload vs. recycle vs. suspend**).
- **`Surface` / `Pane`** already persist the tab's URL, title, and `injectScripts`; `Tab.suspended`
  (ephemeral, not serialized) drives showing the "Enter to open" card for a manually-suspended tab.
- **`WebView.createWebView`** is the single construction path (scheme handler, injected
  scripts, ad-block registration, message handlers) — restoration reuses it as-is.
- **`SystemHealthMonitor`** is the pressure signal source.

## Reload vs. recycle vs. suspend

Four distinct user-facing actions now exist, differing in whether the web content process
survives and whether the view is rebuilt. The memory story is the crux: **a plain reload does
not reclaim the process's resident memory; recycle and suspend do.**

| Action | Process | View | Session state | Memory | Trigger |
|---|---|---|---|---|---|
| **Reload** | reused | reused | untouched | not reclaimed | Cmd-R / reload button |
| **Reload from Origin** | reused | reused | untouched | not reclaimed | Cmd-Opt-R / Option-click reload |
| **Recycle** | torn down + rebuilt | rebuilt fresh | restored via `interactionState` | reclaimed | Cmd-Ctrl-R / Control-alternate menu item |
| **Suspend** | torn down, not rebuilt | dropped to open card | stashed, restored on wake | reclaimed | Control-alternate of Close Tab |

- **Reload** (`Coordinator.reload`) re-navigates the current URL in the same process; **Reload
  from Origin** (`reloadFromOrigin`, Safari's equivalent) additionally bypasses the cache,
  re-fetching the main document and every subresource from the network. Both keep the process,
  so neither helps memory — that's the whole reason recycle exists.
- **Recycle** (`TabViewStore.recycleView`) tears the `WKWebView` and its web content process
  down and immediately rebuilds a fresh one in place, restoring scroll/form/history through
  `interactionState`. It returns the old process's resident memory to the OS while leaving the
  tab looking untouched — a reload that *also* sheds the leaked footprint (the Notion case).
- **Suspend** (`TabViewStore.suspendView`) does the teardown half of recycle but does **not**
  rebuild: the tab drops to its "Enter to open" card and stays `.suspended` indefinitely until
  the user wakes it (`wake`, which clears the lifecycle entry so the next render rebuilds and
  restores). This is the manual form of the eviction this doc proposes to automate.

Both recycle and suspend refuse a tab that is capturing camera or mic (`cameraCaptureState` /
`microphoneCaptureState`) — recycle falls back to a plain reload, suspend does nothing — so a
live call is never dropped. That is the first, already-shipped slice of the eligibility rules
below; audio/screen-share detection is still open.

## Design

### What "eviction" means

Replace a background tab's live `WKWebView` with a lightweight **placeholder** that holds
everything needed to reconstruct it:

```
EvictedTabState {
  url: URL
  title: String
  interactionState: Data?   // WKWebView.interactionState — scroll, form fields, back/forward
  injectScripts: [URL]
  evictedAt: Date
}
```

The webview and its web content process are torn down (freeing the process's resident memory);
the tab, its title, and its position in the layout are untouched. The tab chrome shows the
title (and optionally a subtle "suspended" affordance).

> **Now shipped for the manual path.** `EvictedTabState` is realized concretely as
> `SurfaceLifecycle.suspended` (the placeholder) plus `TabViewStore.pendingRestoreState` (the
> stashed `interactionState`); URL / title / `injectScripts` already live on the `Surface`.
> `Tab.suspended` drives the "Enter to open" card. Automatic pressure-driven eviction (below)
> reuses this exact machinery — it only adds the *policy* that decides when to call
> `suspendView` without the user asking.

### Restoration

When an evicted tab becomes visible (selected, or its pane surfaces), rebuild via
`WebView.createWebView(url:injectScripts:…)` and, before/at first navigation, apply the saved
`interactionState`. `WKWebView.interactionState` (a get/set opaque `Data`) restores scroll
offset, form contents, and the full back/forward list in one shot — this is the mechanism that
makes restore invisible. URL/title are already known so the tab never flashes empty.

### Eligibility — never evict

- The **visible/frontmost** webview in any window.
- Anything **playing audio** or **capturing media** — camera, microphone, or screen share
  (an active Meet tab is the canonical must-never-evict case). WebKit exposes
  `WKWebView.cameraCaptureState` / `microphoneCaptureState`; screen capture and audio playback
  need tracking (see Open questions).
- Tabs with an **in-flight download**, an open **JS dialog**, or a **pending auth challenge**.
- Recently active tabs inside a **grace window** (e.g. last 60 s), to avoid thrashing.

### Trigger policy

Driven by `SystemHealthMonitor`:

1. On **`.warning`**: evict tabs idle beyond a generous threshold (e.g. hidden > 10 min),
   worst-memory-first.
2. On **`.critical`**: evict aggressively — all eligible non-visible tabs, largest first,
   until footprint drops below a target or only ineligible tabs remain.
3. Optional steady-state: an idle-time cap independent of pressure (evict tabs hidden > N min)
   so we don't wait for pressure to shed obviously-dead weight.

Ordering is **LRU + size**: prefer tabs that are both stale and large. Per-webview memory can
be read from the web content process (`WKWebView._webProcessIdentifier` → `phys_footprint`),
reusing the helper-enumeration already in `SystemHealthMonitor`.

### Integration point

Add an eviction coordinator that `SystemHealthMonitor` calls on pressure transitions. Keep the
monitor as the *sensor*; put the *policy* (eligibility, ordering, thresholds) in the
coordinator so it's testable in isolation. The coordinator asks `TabViewStore` /
`SurfaceRegistry` for the eligible set and drives teardown/rebuild through the existing paths.

### Complementary win: shared `WKProcessPool`

Independent of eviction, giving all browser webviews one shared `WKWebViewConfiguration`-level
`WKProcessPool` lets WebKit coalesce same-origin tabs into one web content process (we observed
duplicate processes for the same origin). Lower per-tab overhead means fewer evictions needed.
Small, safe, and worth doing first.

## Edge cases

- **Popups / `window.opener`.** A webview opened via `window.open` shares the opener's config
  to preserve the `opener` link; evicting either breaks it. Treat an opener/opened pair as
  non-evictable while both live, or evict them together.
- **Injected scripts re-run on restore.** `createWebView` re-injects at document start, which
  is correct for a fresh load — verify idempotency for ad-block/tier-2 scripts.
- **SPA scroll restore.** `interactionState` restores native scroll; client-routed SPAs (Notion)
  may re-render and lose position. Acceptable for v1; revisit if jarring.
- **Unsaved form input.** `interactionState` captures standard form fields but not arbitrary
  contenteditable / JS-held state. Never evict a tab with focus or recent input (grace window).
- **Notifications / EventBus.** An evicted tab can't post notifications; confirm nothing relies
  on a background tab staying live to deliver them.
- **Find-in-page**, **reader/personalization state**, and **navigation mid-flight** must be
  saved or the tab made ineligible while active.

## Telemetry

Log through `sessionLog`, matching existing conventions:

- `WebviewEviction: evicted <redacted-url> (idle 14m, ~820 MB) — footprint 9.1→8.3 GB`
- `WebviewEviction: restored <redacted-url> (evicted 22m)`

These pair with the `SystemHealthMonitor` pressure lines to show cause → action → effect.

## Phasing

1. **Phase 0 (done):** `SystemHealthMonitor` — observe pressure, footprint, GPU/helper churn.
2. **Phase 1 (largely done):** save/restore plumbing — `interactionState` stash/restore, the
   `.suspended` placeholder in `SurfaceLifecycle`, and rebuild-on-wake — is shipped and drives
   the manual **Suspend** and **Recycle** actions (the manual trigger). The camera/mic
   exemption is in. **Still outstanding:** shared `WKProcessPool`, and an idle-timeout trigger
   (today suspend/recycle are manual only).
3. **Phase 2:** wire eviction to `SystemHealthMonitor` pressure events with the eligibility +
   LRU-by-size policy, calling the existing `suspendView`. This is the change that prevents the
   incident.
4. **Phase 3:** tune thresholds from real footprint data; consider a visible "suspended" tab
   affordance and a user setting to exempt specific tabs.

## Open questions

- Best way to detect **active screen-share / audio playback** per webview for the exemption
  list — capture-state KVO covers camera/mic; screen share and `<audio>`/WebRTC playback need a
  reliable signal (possibly a private `_isPlayingAudio`/media-state hook, or tracking our own
  `getDisplayMedia` grants).
- Should eviction be **per-window** or **app-wide**? App-wide LRU is simpler and matches how
  memory is shared.
- Is a serialized-to-disk hibernation ever worth it for giant tabs, or is reload always fine?

## Risks

- Evicting something the user still cares about → mitigated by conservative eligibility + grace
  window; when unsure, don't evict.
- Restore latency (a reload) on tab switch → acceptable, and only for tabs that were idle long
  enough to be evicted.
- Private-API dependence for per-webview memory / media state → guard every private access and
  degrade gracefully (skip that tab's size, treat unknown media state as "busy / don't evict").
