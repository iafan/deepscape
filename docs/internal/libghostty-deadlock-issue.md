# Terminal hang: Ghostty renderer stuck in `CVDisplayLinkStop`

**Status:** mitigated, not fixed — recurred on 2026-09-30 with the upstream `draw_mutex` fix
in place (see "Second incident"). Root cause is inside CoreVideo; what we control is how
often we hit it and whether it can freeze the main thread.

## Incident

macOS hang report, 2026-09-21 00:55, Release build in `/Applications`, macOS 26.6.2, arm64.
The UI was unresponsive for 46 s before macOS sampled it (11 samples, all identical).

The process had been running for 41 327 s, i.e. since ~13:27 on 2026-09-20 — before
`edadc5a` (Upgrade libghostty to 27e8b3fa8, 15:22). So the hung binary almost certainly
embedded the **previous libghostty, `7b47213f9`** (2026-08-29), not `27e8b3fa8`. That
matters: see "Upstream history" below. The exact binary (UUID `84A76C64-…`) no longer
exists, so the Ghostty frames in the report can't be symbolicated; the call chains below
are inferred from frame shape and source.

## What the report shows

- **One `renderer` thread is parked in `CVDisplayLink::stop()` → `__psynch_cvwait`**, and
  it last ran **255 s** before sampling — about 3.5 minutes *before* the UI hang began.
  Five Ghostty frames sit between its thread entry and `stop()`, consistent with the
  renderer loop → a callback/mailbox handler → `syncDisplayLink` → `DisplayLink.stop`.
  The other seven renderer threads are idle in `kevent64`.
- **Every `CVDisplayLink` thread is idle** in `CVDisplayLink::waitUntil` (normal between
  vsync ticks). None is running Ghostty's callback, and none is blocked on anything the
  app holds.
- **The main thread is in `-[NSView _setWindow:]` → Deepscape
  (`TerminalView.viewDidMoveToWindow`) → two Ghostty frames → `__ulock_wait2`**, i.e. a
  futex wait (a Zig mutex lock or condition wait) inside a Ghostty C API call made while a
  terminal view was being reparented (a tab switch).

## Interpretation

1. **The primary failure is `CVDisplayLinkStop` never returning.** It's a synchronous
   join with the display link's CoreVideo thread. Ghostty's output callback
   (`displayLinkCallback` in `src/renderer/generic.zig`) only does an `xev.Async.notify`,
   which is a zero-timeout `mach_msg` send (libxev `watcher/async.zig`) and can't block,
   and the link threads are idle. So nothing in our process is holding up the stop: this
   is a lost wakeup / stuck state inside CoreVideo, not a lock cycle in Ghostty or
   Deepscape. Upstream saw the same wedge after wake-from-sleep display reconfiguration
   ([discussion #14150](https://github.com/ghostty-org/ghostty/discussions/14150)).
2. **The UI freeze is a consequence**: the main thread later made a Ghostty call that
   needs the wedged renderer, and blocks forever. Two couplings can do that:
   - **`draw_mutex`** — in `7b47213f9`, `drawFrame`'s no-redraw path calls
     `syncDisplayLink` (and thus `stop()`) *while holding `draw_mutex`*, and the main
     thread takes the same mutex when CoreAnimation asks the layer to draw
     (`ghostty_surface_draw`). Fixed upstream in `72cf50855`.
   - **The renderer mailbox** — main-thread entry points push to the renderer's
     64-slot `BlockingQueue` with `.forever` (`ghostty_surface_set_display_id` in
     `src/apprt/embedded.zig`; size, occlusion, focus and config changes in
     `src/Surface.zig`). A `.forever` push only blocks when the queue is **full**, so this
     path freezes the main thread only after the stalled renderer has let 64 messages
     accumulate. Still present in `27e8b3fa8`.

   Which one fired here can't be settled without symbols; the main-thread frames came
   from the synchronous part of `viewDidMoveToWindow`, which at the time called
   `ghostty_surface_set_display_id`, `ghostty_surface_set_content_scale` and
   `ghostty_surface_set_focus` — all mailbox pushes.
3. **Why this started recently**: upstream `6688aa072` ("renderer: park DisplayLink while
   idle", 2026-08-26, included in `7b47213f9`) stops the display link whenever a surface
   goes idle and restarts it on the next change, instead of stopping it only on
   occlusion. That turns `CVDisplayLinkStop` from a rare call into one made on nearly
   every burst of output, multiplying the chances of hitting the CoreVideo wedge.
   `setMacOSDisplayID` also retargets the link (`CVDisplayLinkSetCurrentCGDisplay`) and,
   when idle, stops it in the same pass — a plausible but unproven trigger.

## Upstream history

| Commit | Date | Effect |
| --- | --- | --- |
| `6688aa072` | 2026-08-26 | Park the display link while idle — frequent `stop()` calls |
| `7b47213f9` | 2026-08-29 | libghostty in the hung build |
| `72cf50855` | 2026-09-07 | Never stop the link while holding `draw_mutex` (fixes the #14150 lock-up) |
| `27e8b3fa8` | 2026-09-20 | Includes `72cf50855` |
| `12752b2ac` | 2026-09-28 | libghostty in the second hung build |

## Second incident (2026-09-30)

macOS hang report, 2026-09-30 22:34, Release build in `/Applications`, macOS 26.6.2, libghostty
`12752b2ac` (includes `72cf50855`). The UI was unresponsive for 28 s before sampling. The
machine had not slept; the process had been up for 74 294 s (since 01:56).

- **Wedge:** one `renderer` thread in `CVDisplayLink::stop()` → `__psynch_cvwait`, last ran
  **73 124 s** before sampling, i.e. at **02:16:12**. The session log has a display
  reconfiguration at that exact second (`WindowPlacementTracker: placing on Wisecoco … /
  LG HDR 4K`, the secondary display's origin shifted), the #14150 trigger. Both
  `CVDisplayLink` threads idle in `waitUntil`, as before. Deepscape pushed no display id at
  that moment (it never calls `ghostty_surface_set_occlusion` either), so the `stop()` was
  most likely the renderer's own idle park (`6688aa072`) racing the reconfiguration.
- **Wedged pane:** that surface's io threads kept running — OSC notifications from its tab
  kept arriving for hours — but nothing was drawn, so the pane looked frozen while the
  shell was alive.
- **Freeze, 20 h later:** the user resized the window. Main thread, symbolicated against
  build 594's dSYM: `-[NSWindow _resizeWithEvent:]` → layout → `TerminalContainer.layout()`
  → `ghostty_surface_set_size` → (inlined `Surface.resize`) → `__ulock_wait2`. `Surface.resize`
  pushes `.resize` to the renderer mailbox with `.forever` (`src/Surface.zig`). A live resize produces a burst of size
  messages, filling the undrained 64-slot queue. The surface's `io` thread blocked at the
  same moment on the same push from `Termio.resize` (`src/termio/Termio.zig`) — its innermost
  frame is the same address as the main thread's — and its `io-reader` stalled behind it.
  (That libghostty was stripped, so its internal frames only resolved to the nearest exported
  `ghostty_*` symbol; see "Instrumentation" for the fix.)

Conclusions:

- The `draw_mutex` fix is not sufficient; the mailbox coupling alone freezes the UI.
- The display-id dedupe (`3f390f1`) doesn't cover this trigger — no display-id push was
  involved.
- A wedge is user-visible long before the freeze (a pane that stops redrawing), and any
  later size/focus/config push to that surface can turn it into an app-wide hang.

## What we've done

- **Upgraded to `27e8b3fa8`** (`edadc5a`), which removes the `draw_mutex` coupling.
- **Skip redundant `ghostty_surface_set_display_id` calls** (`3f390f1`,
  `TerminalView.updateDisplayID` + `lastDisplayID`). A same-screen reparent no longer
  retargets/stops the link or pushes to the mailbox. A genuine cross-display move still
  does.

Neither prevents `CVDisplayLinkStop` from wedging; they reduce how often we call it on
the reparent path and how the main thread can get stuck behind it. The remaining exposure
is the mailbox: if a renderer wedges, the main thread freezes once that surface's queue
fills — which is what happened in the second incident.

## Instrumentation (experimental)

Added in `29d9eec` after the second incident: Deepscape records the wedge itself, so the
next one is on file with its trigger even if no hang report is written. To drop it once
upstream fixes the hang, start from that commit. It consists of:

- **libghostty renderer health** — `ghostty-ext/patches/0002-experimental-renderer-health.patch`
  plus `ghostty-ext/src/renderer_health.zig`. Each renderer brackets every `CVDisplayLink`
  stop/start/`setCurrentCGDisplay` with atomic timestamps and stamps each mailbox drain;
  `ghostty_deepscape_renderer_health(surface)` reads them without taking any lock. The
  launch line `TerminalApp: initialized successfully — libghostty <sha>, experimental:
  renderer-health` says the build has it. Drop the patch once upstream fixes the hang.
- **`TerminalWatchdog`** — every 10 s, off the main thread, pings the main queue and reads
  every live surface's health. It logs only problems, once each, plus their recovery:
  - `main thread unresponsive for N s` / `responsive again after N s`;
  - `terminal F98C renderer stuck in CVDisplayLinkStop for N s, mailbox n/64` (a call over
    2 s), or `not draining its mailbox` (messages left undrained over 5 s on two checks);
  - `terminal F98C mailbox 64/64 full — the next main-thread push to it … blocks`;
  - `slowest display-link call so far took N s` (a near-miss over 250 ms).

  The terminal id is its tab's short id, as `TabViewStore: view(for:) CREATE` logs it.
- **`DisplayChangeLogger`** — every display reconfiguration (per display, with what changed,
  bounds and mode), screen/system sleep and wake, and session lock/unlock. The wedge in the
  second incident could only be tied to a display change through `WindowPlacementTracker`.
- **Release dSYMs** — `scripts/release.sh` copies each archive's dSYMs to
  `~/.deepscape-release/dsyms/<build>/`, and libghostty is built with `-Dstrip=false` so
  those dSYMs carry Ghostty's frames too. `node scripts/symbolicate.mjs <report>` finds the
  dSYM matching the report's binary UUID and resolves every `??? (Deepscape + …)` frame.

## Potential further fixes

Ordered from least to most invasive:

1. ~~**Watch for recurrence on `27e8b3fa8`.**~~ Recurred on `12752b2ac` (see "Second
   incident"); the `draw_mutex` fix alone doesn't prevent the UI freeze.
2. **Local patch: don't stop the link while the surface is visible** — revert to
   pre-`6688aa072` behavior (stop only on occlusion). Removes the idle-park `stop()` calls
   that the second incident points at. Because Deepscape never calls
   `ghostty_surface_set_occlusion`, this means the link effectively never stops for a live
   surface: every surface's link ticks at vsync (an `Async.notify` per frame), which is
   the power cost Ghostty had before `6688aa072`. Wiring up occlusion from the window's
   `occlusionState` would win most of that back, at the cost of reintroducing `stop()` on
   occlusion changes. A narrower variant — skip only the `stop()` branch in
   `syncDisplayLink` when it just retargeted the display — would not have prevented the
   second incident.
3. **Local patch: non-blocking main-thread pushes.** Change the main-thread renderer
   pushes to `.instant` (display id, occlusion, focus are latest-value-wins and safe to
   drop) so a wedged renderer can't freeze the UI. Patching only `set_display_id` just
   moves the freeze to the next resize/occlusion push — the second incident froze on
   `set_size`. Size/config messages carry state and would need coalescing rather than
   dropping; `Termio.resize` makes the same `.forever` push from the io thread. This keeps
   the app alive but leaves the wedged pane undrawn, so it's a backstop for 2, not a
   replacement.
4. **Replace `CVDisplayLink`.** Apple deprecated the `CVDisplayLink` C API in macOS 15 in
   favor of `NSView/NSWindow/NSScreen.displayLink(target:selector:)` (`CADisplayLink`,
   macOS 14+; our minimum is 15.6). That removes the blocking stop entirely, but it's a
   renderer change best done upstream.
5. **`window-vsync = false`** avoids the display link altogether, but Ghostty warns that
   out-of-sync rendering on macOS can cause kernel panics (14.4+). Not recommended.

Any local libghostty patch has to be re-applied on every upgrade (see
`building-ghostty-framework.md`).

## Future: detecting hangs in the field

"Instrumentation" above covers the main-thread watchdog, renderer health, display changes
and release dSYMs. Still open:

- **Automatic stack capture**: once a stall passes a threshold (say 5 s), the watchdog runs
  `/usr/bin/sample <own pid> 3 -file ~/.deepscape/hang-<timestamp>.txt`, with a
  cooldown. `sample` needs no root for the user's own process and records every thread,
  including a renderer stuck in `CVDisplayLink::stop()`.
- **Timing around the reparent-path Ghostty calls**: log before/after
  `ghostty_surface_set_display_id`, `set_content_scale` and `set_focus` in
  `TerminalView.viewDidMoveToWindow` when a call exceeds ~50 ms. A permanent hang leaves a
  "before" with no "after", naming the call without symbolication.
- **Keep the evidence across a relaunch**: the session log is cleared on every launch
  (`SessionLog.swift`), so a force-quit + relaunch erases it. Rotate the previous log to
  `session.prev.log` instead, and keep `hang-*.txt` captures out of the launch cleanup.
- **MetricKit** (`MXMetricManager`, `MXHangDiagnostic`) is a zero-infrastructure
  complement: macOS delivers hang call trees on a later launch, though delivery is delayed
  and not guaranteed.

## Diagnosing a recurrence

Start with the session log (copy it before relaunching — it's cleared on launch): the
`TerminalWatchdog` lines give the wedge's time, terminal and call, and the
`DisplayChangeLogger` lines just before it give the trigger. For a hang report, run
`node scripts/symbolicate.mjs <report>`; a debug build's frames need that build's own dSYM
from DerivedData. In the report, check:

- the `renderer` thread in `CVDisplayLink::stop()` and its "last ran" age versus the hang
  duration (wedge first, freeze later = the coupling story above);
- the `CVDisplayLink` threads — if one is ever *not* in `waitUntil` (e.g. blocked on an app
  lock or the main thread), the diagnosis above is wrong and it's a real cycle;
- the main thread's Ghostty entry point — a `ghostty_surface_draw` there points at a mutex,
  anything else at a full mailbox.
