# Terminal hang: Ghostty renderer stuck in `CVDisplayLinkStop`

**Status:** mitigated, not fixed. Root cause is inside CoreVideo; what we control is how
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
| `27e8b3fa8` | 2026-09-20 | Current libghostty; includes `72cf50855` |

## What we've done

- **Upgraded to `27e8b3fa8`** (`edadc5a`), which removes the `draw_mutex` coupling.
- **Skip redundant `ghostty_surface_set_display_id` calls** (`3f390f1`,
  `TerminalView.updateDisplayID` + `lastDisplayID`). A same-screen reparent no longer
  retargets/stops the link or pushes to the mailbox. A genuine cross-display move still
  does.

Neither prevents `CVDisplayLinkStop` from wedging; they reduce how often we call it on
the reparent path and how the main thread can get stuck behind it. The remaining exposure
is the mailbox: if a renderer wedges, the main thread freezes once that surface's queue
fills.

## Potential further fixes

Ordered from least to most invasive:

1. **Watch for recurrence on `27e8b3fa8`.** If it doesn't recur, the `draw_mutex` fix
   was likely what turned the wedge into a UI freeze, and we can stop here.
2. **Local patch: don't stop the link while the surface is visible** — revert to
   pre-`6688aa072` behavior (stop only on occlusion). Removes almost all `stop()` calls at
   a small power cost. A narrower variant: skip only the `stop()` branch in
   `syncDisplayLink` when it just retargeted the display (keep the `start()` branch; a
   bare `return` there would leave a surface with pending work unsynced).
3. **Local patch: non-blocking main-thread pushes.** Change the main-thread renderer
   pushes to `.instant` (display id, occlusion, focus are latest-value-wins and safe to
   drop) so a wedged renderer can't freeze the UI. Patching only `set_display_id` just
   moves the freeze to the next resize/occlusion push. Size/config messages carry state
   and would need coalescing rather than dropping.
4. **Replace `CVDisplayLink`.** Apple deprecated the `CVDisplayLink` C API in macOS 15 in
   favor of `NSView/NSWindow/NSScreen.displayLink(target:selector:)` (`CADisplayLink`,
   macOS 14+; our minimum is 15.6). That removes the blocking stop entirely, but it's a
   renderer change best done upstream.
5. **`window-vsync = false`** avoids the display link altogether, but Ghostty warns that
   out-of-sync rendering on macOS can cause kernel panics (14.4+). Not recommended.

Any local libghostty patch has to be re-applied on every upgrade (see
`building-ghostty-framework.md`).

## Future: detecting hangs in the field

This hang was only diagnosable because macOS happened to write a hang report, and macOS
doesn't always write one — the reporter of #14150 got no "Not Responding" and no report,
and had to run `spindump` by hand. A few additions would make a recurrence visible on any
machine:

- **Main-thread watchdog** (e.g. `HangWatchdog.swift`): a background thread pings the main
  queue about once a second, and logs `HangWatchdog: main thread unresponsive for N s`
  (and the stall's total length if the main thread recovers). `sessionLog` writes on its
  own serial queue, so it keeps working while the main thread is frozen.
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
- **Keep release dSYMs**: have `scripts/release.sh` copy each archive's `.dSYM` aside per
  build number, so Ghostty frames in any future report or capture can be resolved with
  `atos`.
- **MetricKit** (`MXMetricManager`, `MXHangDiagnostic`) is a zero-infrastructure
  complement: macOS delivers hang call trees on a later launch, though delivery is delayed
  and not guaranteed.

## Diagnosing a recurrence

Keep the dSYM of any build you run day-to-day (`build/Deepscape.xcarchive/dSYMs`), since
the Ghostty frames are only symbolicatable against the exact binary's UUID. In the report,
check:

- the `renderer` thread in `CVDisplayLink::stop()` and its "last ran" age versus the hang
  duration (wedge first, freeze later = the coupling story above);
- the `CVDisplayLink` threads — if one is ever *not* in `waitUntil` (e.g. blocked on an app
  lock or the main thread), the diagnosis above is wrong and it's a real cycle;
- the main thread's Ghostty entry point — a `ghostty_surface_draw` there points at a mutex,
  anything else at a full mailbox.
