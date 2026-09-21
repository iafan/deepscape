# Surface Registry — Implementation Plan

Status: **complete** (all phases done). This document is the source of truth for making
surfaces (browser views, terminals, plugin views) movable between windows while staying
alive. Kept as the reference for how the shipped system works; the *Open questions* below
are future polish, not blockers.

## Goal

Let a surface (tab) be **moved between windows**, **detached into its own window**,
and **dropped into another tab group** — everything you expect from a modern
Chromium browser — **without the surface being torn down and recreated**. A moved
browser keeps its page and scroll position; a moved terminal keeps its running
shell; a moved plugin keeps its instance.

## Why this is hard today

A live surface's lifetime is currently bound to a **window** and keyed by a **tab
id**:

- `TabViewStore` is `@State` in `ContentView` → **one instance per window**. It owns
  the `WKWebView` / `TerminalContainer` in `views[tabID]`.
- The store keys by **tab id**, not the surface's own id. That's why splitting a tab
  needs the `transferView(from:to:)` re-keying hack, and why garbage collection
  (`removeAll(except:)`) is per-window.

Moving a tab to another window would leave the destination window's store with no
view for that tab id, so it would **recreate** the surface — reload the page,
restart the shell. Exactly what we must avoid.

Two seeds of the fix already exist: `Surface` has its **own stable `id`** (distinct
from the tab id), and plugin instances are **already** app-level
(`static pluginCoordinators`, `PluginManager.shared`).

## Mental model

Model it like Chromium's `WebContents`:

> A **tab owns exactly one surface**. The surface is a heap object living in an
> **app-level registry**, keyed by its **own stable id**, decoupled from any window.
> **Windows are pure views** that borrow the surface's `NSView` and reparent it into
> their own hierarchy.

Moving a tab is then just **moving a value in the pane tree** — the live surface
never notices.

### The key invariant

If the registry keys by **surface id**, and garbage collection runs over the
**union of all windows' referenced surface ids**, then an atomic tab-move (remove
`Tab` from group A, insert into group B in a single model edit) **never** lets the
reference reach zero. The move is race-free by construction — no manual reference
counting, no transfer-view dance. The "reference" is simply *"some tab in some
window points at this surface id."*

## Three concerns, separated

| Concern | What it is | Where it lives |
|---|---|---|
| **Identity** | `SurfaceID` — stable for the surface's whole life | unify on the existing `Surface.id` |
| **Descriptor** | the `Surface` value: app kind, url, cwd, args… | stays embedded in the pane tree (serializable) |
| **Live instance** | `WKWebView` / `TerminalContainer` + coordinator + zoom + search state | new `LiveSurface`, owned by `SurfaceRegistry.shared` |

`LiveSurface` bundles what is today scattered across `TabViewStore` as parallel
dictionaries keyed by tab id (`views`, `coordinators`, `cachedSurfaces`,
`searchStates`) into **one object keyed by `SurfaceID`**. Zoom, find/search, focus,
and cwd tracking then travel *with* the surface automatically — they are its
properties, not the window's.

## Key decisions

These are settled unless this doc says otherwise.

1. **Registry keys by surface id, not tab id.** `Surface.id` becomes the single
   stable identity for a live surface, for its whole life, across splits and moves.

2. **The `Surface` value stays embedded in the pane tree.** Tabs are *not* reduced
   to a bare `SurfaceID` handle. The value-typed tree is what makes SwiftUI diffing,
   JSON config round-tripping, and the DeepscapePreview target work. Discipline:
   `LiveSurface` is authoritative for *live* state (cwd, current URL, zoom, search);
   the embedded `Surface` is the last-known **spec**, reconciled on save — which is
   already how terminal cwd write-back works today.

3. **Rendering reparents, it does not own.** The content view removes the surface's
   `NSView` from its old superview and installs it in the current window's hierarchy
   in `updateNSView`. `WKWebView` and the Ghostty surface both survive cross-window
   reparenting; the gotchas are re-establishing first responder (we have
   `focusView`) and giving terminals a relayout kick.

4. **Ownership is logically 1:1** (a surface belongs to one tab), mediated by the
   registry so windows are pure views. GC is global (union across
   `WindowController.allControllers`), which makes the move invariant above hold.

5. **The plugin-facing identity becomes the surface id.** The UUID baked into a
   plugin's tab URL (`constructTabURL`) and echoed back in messages is currently the
   tab id; it becomes the surface id. This is strictly better — stable across splits
   and moves — as long as URL construction, the `pluginCoordinators` key, and
   `postPluginMessage` lookup all switch together.

6. **GC is deferred, not immediate — a grace window for undo/redo.** When a surface
   becomes unreferenced (last tab closed, window closed), it is **not** destroyed at
   once. Instead the registry stamps it with an **end-of-life timestamp** (`eol = now`)
   and a periodic sweep destroys only entries where `now >= eol + grace` (grace ≈ 60s).
   While an entry is within its grace window it stays fully live (browser page,
   running shell, plugin instance), so an **undo** that restores the closed tab/window
   re-references the surface, clears its `eol`, and the user gets their surface back
   *with all state intact* — no reload. Re-referencing must clear `eol`; a fresh
   reference to an expiring surface revives it. Immediate teardown is reserved for the
   cases that must not linger (app-type change recreating a view, explicit "close for
   good"); everything driven by structural edits goes through the timed path. This
   replaces Phase 0's tombstone-on-close model, whose `closedSurfaceIDs` set exists
   precisely to prevent resurrection — under deferred GC, *controlled* resurrection
   within the grace window is the feature, so that set is reworked into the eol scheme.

   > **Known issue this fixes — window-close GC oscillation.** Observed while testing
   > Detach (see Phase 2): closing a window runs `gcUnreferenced` *synchronously* in the
   > `willClose` handler, destroying that window's surfaces **before** SwiftUI tears its
   > containers down. Each teardown render then calls `view(for:)`, which *recreates* the
   > just-destroyed surface — a `GC remove → CREATE → GC remove → CREATE …` loop that
   > briefly relaunches terminals / reloads webviews *while the window is closing*. The
   > deferred-`eol` model eliminates this for free: a closing window's surfaces are
   > stamped, not destroyed, so teardown renders reuse the still-live surface and the
   > sweep reaps it later, after the window (and its containers) are gone. (Until `eol`
   > lands, a stopgap is to defer the close GC past teardown, or tombstone the
   > truly-unreferenced surfaces so a stale teardown render returns a blank view.)

## Architecture (target)

```
SurfaceRegistry.shared              (app-level; replaces the per-window TabViewStore)
   live: [SurfaceID: LiveSurface]
   ├─ view(for:) / createIfNeeded   → hands the NSView to whoever renders it now
   ├─ gc(referenced: Set<SurfaceID>)→ destroy any surface no window's tabs reference
   └─ routing: notifications / cwd  → resolved to the current host window

Tab ──carries──▶ Surface (descriptor, stable id) ──id──▶ LiveSurface (live view)
PaneView / TabContentContainerView: reparents the registry's NSView into *this* window
```

## Phased migration

Each phase is independently shippable; nothing before Phase 3 changes user-visible
behavior, so the risky cross-window work lands on already-proven decoupling.

### Phase 0 — re-key the store by surface id  *(done)*

Still one `TabViewStore` per window, but keyed on `Surface.id` instead of tab id.

- Add `Tab.surfaceID` (`surface?.id`).
- Re-key `views`, `coordinators`, `cachedSurfaces`, `searchStates`,
  `closedTabIDs`, and the static `pluginCoordinators` by surface id.
- Store methods that took a bare `tabID: UUID` now take a `surfaceID: UUID`;
  callers pass `tab.surfaceID`. Methods taking a whole `Tab` derive it internally.
- `onTabNotification` / `onSearchMatchInfo` emit the surface id; the find-bar state
  (`FindCoordinator.states`) and notification suppression re-key by surface id.
- Bake the surface id into the plugin URL / messaging (decision 5).
- **Delete `transferView(from:to:)`** — splitting no longer re-keys anything,
  because the surface id is stable as `.surface(surface)` moves into the new leaf
  tab. Its two call sites (`WindowController` split paths) simply drop the call.

Payoff even before any move: kills the `transferView` hack and fixes the
conceptual debt. Behavior-preserving.

**Findings from Phase 0 (revisit after the feature is complete):**

- **`syncStore` churn.** `ContentView.syncStore()` runs on essentially every SwiftUI
  update — often several times a second, sometimes twice in the same millisecond —
  and each call runs a **full GC (`removeAll`) plus `updateView` over every tab**.
  Harmless today, but once the store is an app-wide registry (Phase 1) a global GC
  on every render tick across all windows is wasteful. Make GC **event-driven** (run
  on structural change / window open-close, not per-render). This also removes the
  Phase-3 hazard where a transient render mid-move — a surface momentarily absent
  from `allTabs` — would tear the surface down; the atomic-move + union-GC invariant
  is what protects against that.
- **A tab-id/surface-id mismatch nearly shipped.** The GC valid-set was still built
  from tab ids after the store re-keyed to surface ids, so every surface was pruned
  the instant a tab lost focus. Fixed by feeding `removeAll` `compactMap(\.surfaceID)`
  and renaming its param `validSurfaceIDs`. Audit every remaining place that builds an
  id set for the store (session save, layout serialization) for the same class of bug.
- **Instrumentation.** Structural lifecycle logging is in place (surface CREATE /
  removeView / GC / TOMBSTONE / container attach+reassert). The high-frequency
  per-render logs (`view(for:) reuse`, `syncStore`) were trimmed after verification.

### Phase 1 — hoist to `SurfaceRegistry.shared`  *(done)*

**Deviation from the original sketch, decided during implementation.** The `@State`
per-window store is *not* deleted. It splits in two:

- **`SurfaceRegistry.shared`** — the app-level heap: every storage collection (views,
  coordinators, cached surfaces, plugin coordinators, tombstones, search state, `eol`)
  plus the *context-free* lifecycle (`removeView`, `closeView`, `removeAll`,
  `gcUnreferenced(excluding:)`, `postPluginMessage`). One instance for the whole app.
- **`TabViewStore`** — kept as a thin **per-window facade** holding the state that is
  genuinely per-window and whose endpoints live in the SwiftUI View layer: the project
  directory, app overrides, and notification/search-result routing, plus the
  create/update/search logic that reads and writes the shared heap.

Why keep the facade: notification suppression + `EventBus` posting and the find bar
(`FindCoordinator.states`) live in `ContentView`/`FindCoordinator`, reachable only
through closures a window installs — not from the controller. Threading a routing
sink and `appOverrides` down to the deep `view(for:)` render call site would be a
large, risky change whose only Phase-1 payoff is "still works the same." The facade
carries that context with zero behavior change, and the shared heap is what actually
unblocks Phase 3 (any window can look up a moved surface's live view). Routing a
moved surface's notifications to its *new* host is a Phase 3 task.

GC is now the **global union** across `WindowController.allControllers` (a window
close reaps the closed window's orphaned surfaces via `excluding:`). It still runs
from `syncStore` per render for now — making it event-driven is the Phase 0 finding
to revisit. `eol`/deferred-GC stays dormant (immediate GC) until undo/redo needs it,
so no user-visible lingering of closed surfaces yet.

Original sketch (still the eventual direction):

Promote the store to an app-level singleton; remove the per-window `@State`; wire
every window to it. GC becomes a global union across `WindowController.allControllers`
and **event-driven** (run on structural change, not per-render — see Phase 0 findings).
Plugin registry folds in naturally (it is already static). Rename `TabViewStore` →
`SurfaceRegistry`, and bundle each surface's dictionaries into a `LiveSurface` value
that also carries its **`eol` timestamp** (decision 6): an unreferenced surface is
stamped rather than destroyed, and a periodic sweep reaps only the expired ones. This
is the lifecycle the future undo/redo of session changes (reopen a closed
tab/window with its live surface) depends on.

### Phase 2 — reparenting render  *(current — validated via Detach)*

**Test vehicle:** a **Detach** tab context-menu item (an early Phase 3 move) is the way
we exercise cross-window reparenting, since reparenting can't be triggered without a
move. It creates a new window hosting the *live* `Tab` and removes it from the source:

- `WindowController.adoptSingleTab(_:)` installs the live tab as the new window's whole
  content (reusing the stable `rootGroup`), **synchronously** — bypassing `apply`, whose
  `.group` scene path reconciles a placeholder New Tab in asynchronously and would clobber
  the adopted tab.
- `WindowManager.createWindow(liveTab:)` takes that path; the frame is still applied by the
  existing deferred `applyWindowFrame`.
- Ordering is the GC-safety crux: the new window is created (and references the surface)
  **before** the source removes the tab, so the global-union GC never sees the surface
  unreferenced. Then `TabContentContainerView` reparents the shared `NSView` into the new
  window on the next render — no reload.
- Known gap (Phase 3 proper): a detached terminal's notifications still route to the
  window that *created* the surface, since routing is captured at creation. Fine for
  validating reparenting; to be fixed when routing follows the surface's host.

> **Reparent tug-of-war on move — FIXED (ownership guard).** The *source's*
> about-to-be-dismantled container was grabbing the shared `NSView` back
> (`attach surface … → <source container>`) after the destination already took it. On
> **detach** this self-healed (the deferred `reassertSurface` won the tug-of-war), but on
> **attach-into-another-window** it did **not**: the source window *closes* as its last tab
> leaves, so its teardown render grabbed the surface and then the window died with the
> surface still inside it (`viewDidMoveToWindow window=false`), orphaning it outside any
> window. The destination container, already in-window and stable, never re-asserted (its
> own `viewDidMoveToWindow` doesn't fire on merely gaining a child), so the terminal stayed
> **blank until a resize nudge** forced a fresh render that re-homed it.
>
> Fix (`TabContentContainerView`): ownership is decided from the live tab tree, not by
> racing deferred reasserts. `TabContentContainer.isLegitimateHost(for:)` resolves the
> container's owning `WindowController` (via `tabViewStore` identity) and checks the tab is
> still in that window's `allTabs`; `updateNSView` and `reassertSurface` both refuse to
> (re)claim a surface for a tab this window no longer owns. The source's steal is rejected
> (`refusing surface … — tab not in this window`), the surface stays in the destination, and
> the deferred reparent redraw (below) draws it in place — no nudge. Split-collapse is
> unaffected (the tab stays in the same window, so the survivor still reasserts).
>
> **Cross-window renderer rebind (`TerminalView`).** A terminal moved to another window
> keeps Ghostty's renderer bound to the *old* window's display, so the new drawable is never
> refreshed. On reparent, `viewDidMoveToWindow` now calls `updateDisplayID`
> (`ghostty_surface_set_display_id` for the current screen) and schedules a deferred
> redraw (re-push display id + content scale, then `ghostty_surface_draw`) on the next tick,
> once `bounds` have settled — otherwise the renderer shows a stale frame.
>
> **Same-window move orphaning (`TabContentContainerView`) — FIXED.** The ownership guard
> above is *window*-scoped, so it doesn't cover a group→group move within one window (the tab
> stays in the same window's `allTabs`). Such a move enters no new window, so the destination
> container's `viewDidMoveToWindow` never fires and the `viewDidMoveToWindow`-only reassert
> never ran — the moved surface could end up in the source group's container, which is then
> torn down, orphaning it (`window=false`) until an unrelated re-render (e.g. the window
> losing focus) re-homed it. A browser tab stayed **blank** in the meantime. Fix: the deferred
> reassert is extracted into `scheduleReassert()` and also called right after a container
> *attaches* a surface (not only when it enters a window). Deferred to the next tick, it reads
> the *settled* `hostedTab`, so whichever container legitimately hosts the tab reclaims its
> surface and the tug-of-war resolves deterministically.
>
> **WKWebView repaint on reparent (`WebViewContainer`).** A `WKWebView` composites its content
> from a separate process whose layer isn't re-attached when the view is moved between
> superviews/windows, so after any reparent (including the reassert re-home above) it shows a
> blank/stale frame until the window's occlusion state next changes. `WebViewContainer` forces
> a frame nudge (inset 1pt, restore next tick) — the same trigger as a manual resize — from
> **both** `viewDidMoveToSuperview` (catches the same-window move, where `addSubview`
> reparents directly with no window transition) and `viewDidMoveToWindow` (catches the
> new-window case where an ancestor enters a window without this view's own superview
> changing). The terminal's analogous rebind is the `updateDisplayID`/redraw above.


Teach `TabContentContainerView` / `PaneView` to reparent the registry's view into
the current window rather than assume it belongs to this window's store. Handle
first-responder restore and terminal relayout on reparent.

### Phase 3 — menu-driven move operations  *(done)*

Incremental, each testable/committable:

1. **Detach → new window** — done in Phase 2 (`createWindow(liveTab:)` + `adoptSingleTab`).
2. **Move to another tab group** — done. A "Move to ▸" tab context-menu submenu lists
   every window as a section (`windowMenuLabel`) and, under each, its visible panes (tab
   groups) labeled `{N} tabs (name, name, …)` (`groupMoveLabel` — first two titles, each
   trimmed to 30 chars). Picking a group moves the live tab into it — same window (group to
   group across a split) or another window — via `WindowController.moveTab(id:in:toGroup:in:)`
   → `receiveTab(_:into:)` on the destination, then remove from the source. The tab's own
   group is excluded (a no-op target). Same GC-safety ordering as Detach: add to the
   destination first (so the surface is referenced there), then remove from the source, so
   the global-union GC never sees it unreferenced. Exercises reparenting into a group that
   *already has content*. Moving a window's **last** tab out closes that (now-empty) window
   rather than leaving a blank New Tab — the New-Tab fallback is for *closing* a tab, not
   moving one away; an emptied pane in a still-populated split keeps the fallback.
3. **Routing follows the host** — done. The terminal notification closure no longer
   captures the creating window's facade; it calls `SurfaceRegistry.deliverNotification`,
   which resolves the surface's *current* host window (the controller whose tab tree
   contains it) at fire time and invokes that window's `onTabNotification` (suppression +
   EventBus post use the host's context). cwd tracking needed no change — it is pull-based
   (whichever window serializes the tab reads the live pwd from the shared registry), and
   search-result routing is already host-correct (initiated by the host's find bar).

The menu-driven moves prove the whole mechanism. What remains is ordered below;
**drag-and-drop is deliberately last** (see final phase).

### Phase 4 — deferred-`eol` GC + undo/redo foundation  *(done)*

Implemented decision 6: instead of destroying an unreferenced surface immediately,
`gcUnreferenced` **stamps** it with an `eol` time and `sweepExpired` reaps only entries
past the grace window (60s); being referenced again clears the stamp (revival).
`closeView` blanks the render (`closedSurfaceIDs`, so a collapsing pane doesn't flash the
closed content) and stamps rather than destroying. A 20s timer sweeps while anything is
pending; `removeView` stays immediate for app-type-change recreation. `closedSurfaceIDs`
is now bounded (cleared on sweep and on revival). This:

- **Fixes the window-close GC oscillation** (see the note under decision 6): a closing
  window's surfaces are stamped, not destroyed, so teardown renders reuse them and the
  sweep reaps them after the window and its containers are gone.
- **Lays the foundation for undo/redo of session changes** — reopening a just-closed
  tab/window re-references its still-live surface, so it comes back with full state.

> **Follow-up this introduced — suspend stamped surfaces — DONE (Phase 5).** A stamped
> surface used to stay *fully live* through its grace window, so a closed browser tab kept
> **playing audio for up to ~60s**. Now `stamp` suspends the surface's `WKWebView`
> (`setAllMediaPlaybackSuspended(true)`, which stops audio and pauses video; WebKit also
> throttles the now-windowless view's timers on its own), covering both browser and plugin
> surfaces; the revival path in `gcUnreferenced` unsuspends. Terminals intentionally keep
> running (undo should restore the live shell and any running command), just detached from
> view.

### Phase 5 — cleanup / hardening  *(done)*

- ~~**Suspend stamped (grace-window) surfaces**~~ — **done** (introduced by Phase 4). When a
  surface is stamped, `SurfaceRegistry.suspend` calls `setAllMediaPlaybackSuspended(true)` on
  its `WKWebView` (browser or plugin), so a closed tab stops audio/video within its grace
  window; WebKit throttles the windowless view's timers on its own. The revival path
  (`gcUnreferenced`) unsuspends. Terminals intentionally keep running (undo should restore
  the live shell), just detached from any view. The deferred-GC grace window is now
  inaudible/inactive to the user while staying revivable.
- ~~The self-healing reparent flicker on move~~ — **done** (Phase 2 note): the ownership
  guard (`isLegitimateHost`) decides ownership from the live tab tree, so the source no
  longer grabs a moved surface back. This also fixed the attach-into-another-window
  blank-terminal bug (source window closing orphaned the surface until a nudge).
- ~~Make GC **event-driven**~~ — **done** (the Phase 0 finding). `syncStore` now calls
  `SurfaceRegistry.setNeedsGC()`, which coalesces the many change signals in one runloop turn
  (several windows syncing for one edit) into a single sweep. `gcUnreferenced` then keeps the
  referenced-surface union from the previous run (`lastReferenced`) and **skips its work when
  that union is unchanged** — a pane switch, tab reorder, or config update fires the same
  signals but leaves the set intact, and a new orphan can only appear by an id *leaving* the
  union. So the sweep's work runs only on genuine structural change, without having to
  enumerate every mutation site (a missed one would leak a live surface). Window close stays
  a synchronous `gcUnreferenced(excluding:)` so a closing window's orphans are stamped at once.

### Phase 6 — session persistence  *(done)*

Verified `SessionManager` (already app-level, one `session.json`) across the new moves —
exit and relaunch restores the moved layout. No code changes were needed; the two window
kinds already behave correctly by design:

- **Ad-hoc windows** (created by Detach / by moving a tab into a new window) have no
  `configPath`, so they serialize their **full live layout inline** (`currentWindowConfig()`)
  and restore exactly as left — a tab moved out into its own window comes back.
- **Config-backed windows** store only their **path** and restore fresh from the project's
  `.deepscape/*.json`. So live edits to such a window — including a tab **moved into** it —
  are intentionally **not** persisted: the window resets to its declared config on restore.
  This is the expected contract (a project config is the source of truth for its window), and
  the moved tab isn't lost overall — it lives in the session as part of whichever ad-hoc
  window now holds it, or is dropped along with the config-backed window's declared state.

Closing a window via a move persists the right set (`currentEntries()` walks the live
`orderedWindows`, so the emptied+closed window drops out). Routing and cwd already follow the
host (Phase 3), so those needed nothing here.

### Phase 7 — drag-and-drop  *(done)*

Drag a tab out of a tab strip into another window's tab strip (insert at a drop index),
reorder within its own strip, or drop it in empty space to detach into a new window. It
reuses the `receiveTab`/`moveTab`/`detachTab` machinery unchanged; the new work is the drag
interaction and an index-aware move.

- **AppKit drag overlay (`TabDragArea` in `TabBar.swift`).** A transparent layer-backed
  `NSView` sits above the SwiftUI tab buttons, reusing the `tabFrames` the bar already
  measures. It owns left mouse: a `mouseDown` tracking loop (`window.nextEvent(matching:)`)
  distinguishes a **click** (→ `onSelect`, preserving the old button behavior) from a **drag**
  past a 4pt threshold (→ `beginDraggingSession`). Its `hitTest` claims a left press only when
  it lands *on a tab* — the strip's empty background still drags the window — but accepts drops
  anywhere on the strip; right-clicks and scroll fall through to `RightClickArea` / the
  `ScrollView` below. The drag image is a `cacheDisplay` snapshot of the tab's rendered pill.
- **It is both `NSDraggingSource` and destination.** The pasteboard carries only the dragged
  `Tab.id` (a process-private UTI). `draggingUpdated` computes the insertion index from the
  pointer vs. each tab's midpoint (axis-aware for vertical strips) and draws an accent
  insertion line; `performDragOperation` hands `(tabID, index)` to the strip. If the session
  ends with `operation == []` (dropped on empty space / this window's content / the desktop —
  no strip accepted it), the source detaches the tab into its own window.
- **Model hand-off (`TabDragSession` in `TabDragging.swift`).** `drop` locates the source
  window/group by scanning `allControllers`' `rootPane.allGroups` for the tab id, then calls
  `moveTab(…, at: index)`; `detach` calls `detachTab`. Both go through the existing
  referenced-before-removed ordering, so the global-union GC never sees the surface
  unreferenced — a dragged browser/terminal/plugin keeps its live surface, no reload.
- **Index-aware move.** `receiveTab(_:into:at:)` and `moveTab(…, at:)` gained an optional drop
  index (the menu-driven move still appends with `nil`). A drop onto the tab's **own** group is
  a pure in-array **reorder** (no surface re-reference); a cross-group drop inserts at the
  index. Moving a window's last tab out still closes the emptied window (unchanged).
- **Native window drag had to be disabled (`WindowManager.createWindow`).** The tab strip
  lives in the window's titlebar region, which the window server marks draggable; a tab
  press-drag therefore also moved the *window*, in parallel with our drag session (the server
  builds its draggable-region map from the view hierarchy and skips a transparent overlay's
  `mouseDownCanMoveWindow`, and the move latches at physical mouse-down before any AppKit
  handler can veto it — a per-gesture `isMovable` toggle was too late). Fix: the window is
  created with `isMovable = false`, and the existing top **drag strip** (`WindowDragView`)
  re-enables movement only around its `performDrag(with:)`. So the strip is now the *sole*
  window-move handle — which it already visually advertises (the hover highlight).
- **Decoupling for the preview target.** `TabBar.swift` is a member of DeepscapePreview, so the
  `WindowController`-touching logic stays in `TabDragging.swift` (main target only); only the
  pasteboard type + in-flight `draggedTabID` live in `TabDragPasteboard` inside `TabBar.swift`,
  keeping the bar previewable.

**Detach preview (the new-window affordance).** A drag that would detach now shows a **focus
frame** the size of the source pane, following the cursor, so the user sees the window that will
be created before dropping — and the new window materializes exactly there.

- **Overlay (`TabDetachPreviewWindow` in `TabBar.swift`).** A borderless, `ignoresMouseEvents`,
  `.floating` window drawing a rounded accent border + faint fill. Ignoring mouse events is the
  crux: it sits under the cursor over a large area but is transparent to the drag session, so
  destination strips beneath it still receive `draggingEntered`/`Updated` — which is what keeps
  the show/hide decision accurate.
- **Sizing & tracking.** The source pane's screen frame is resolved lazily at drag start
  (`paneScreenFrame`, `group.frameInWindow` → `window.convertToScreen`, threaded
  `PaneTreeView → TabStripView → TabBar → TabDragArea`). A `grabOffset` from the pane origin to
  the mouse holds the tab under the cursor; `draggingSession(_:movedTo:)` repositions the overlay
  each move via `NSEvent.mouseLocation`.
- **Only shown when a detach will actually occur.** `paneScreenFrame` returns `nil` — no overlay
  built — when `windowController.allTabs.count <= 1`, mirroring `detachTab`'s own guard: the
  window's only tab has nowhere to detach to, so no new-window affordance appears. A lone tab in
  one pane of a *split* window still previews (dragging it out does detach).
- **Show/hide.** Destination strips set `TabDragPasteboard.activeDropTarget` (true in
  `draggingUpdated` for any non-`.none` decision, false in `draggingExited`); the source reads it
  in `movedTo` and orders the overlay out while over an accepting strip, in otherwise. It starts
  hidden (the drag begins over the source strip).
- **Placement on drop.** `endedAt` captures the overlay's frame and passes it through
  `onDetachTab(tabID, frame)` → `TabDragSession.detach(frame:)` → `detachTab(frame:)` →
  `createWindow(liveTab:frame:)`, which `setFrame`s the window there instead of the config default.
  A `nil` frame (no preview / degenerate pane) falls back to the old default placement; the
  context-menu detach still passes `nil`.
- **Instant appearance.** A detach drop ends the session unaccepted (`operation == []`), which
  AppKit otherwise answers with a slide-back-to-origin animation — the tab flew back to the drag
  start before the window appeared. `session.animatesToStartingPositionsOnCancelOrFail = false`
  suppresses it, so the detached window opens immediately on release.

Known gaps (candidates for Phase 8 polish): no drop animation / gap-opening in the destination
strip (the insertion line is the only affordance), and the *in-strip* drag image is still a static
pill snapshot rather than a live-following preview.

### Phase 8 — cleanups  *(done)*

Trimmed the development diagnostics down to a sustainable structural set, and made the
logger itself cheaper, now that the surface machinery has proven stable in daily use.

- **Logger off the main thread.** `sessionLog` now dispatches the file write onto a serial
  queue holding one long-lived, end-seeked `FileHandle`, instead of an open/seek/write/close
  per call on the caller's (usually main) thread. The message is an `@autoclosure` built on
  the caller — kept non-escaping, so no `self.` churn at the call sites.
- **Cut the per-interaction noise.** Removed the lines that fired on ordinary rendering:
  the per-render/per-switch surface lines in `TabContentContainerView` (`attach surface`,
  `refusing surface`, `reassertSurface`), and the low-signal lifecycle chatter in
  `SurfaceRegistry` (`closeView`, `stamped`, `suspended`/`unsuspended`, `revived`).
- **Collapsed the double-logs.** One line each where two had described the same event:
  `removeView` (dropped its per-kind "destroyed …" sub-lines), `detachTab` (was
  `moving` + `detached into new window`), and surface creation in `TabViewStore` (dropped
  `created webview/terminal/plugin …`; the `view(for:) CREATE …` line already carries id,
  app, container type, and registry total).
- **Kept the genuine one-per-transition markers:** `view(for:) CREATE`, `removeView`,
  `sweeping`, the move operations (`detachTab`/`moveTab`/`receiveTab`/`adoptSingleTab`),
  and plugin lifecycle (`ready, navigated` / `launch failed`).
- **Doc-comment fix.** The `gcUnreferenced` description had drifted above `setNeedsGC` in
  `SurfaceRegistry`; moved it back onto `gcUnreferenced`.

## Open questions

- **Detach animation / drag hand-off:** keep the source tab live until drop (simple)
  vs. a "parked" holder in the registry (Chromium-style). Start with keep-until-drop.
- **Focus after reparent:** confirm the exact sequence that restores first responder
  for both `WKWebView` and `TerminalContainer` across windows.
- **Per-window appearance:** a surface may move between windows with different theme
  overrides; decide whether the surface re-styles on move or keeps its origin theme.
