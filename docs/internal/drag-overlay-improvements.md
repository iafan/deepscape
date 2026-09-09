# Drag overlay: let hover reach the tabs (Option A — hole-punch geometry)

## Problem

The window-drag handle (`WindowDragStripBar`, `WindowDragStrip.swift`) is a full-width
20pt overlay laid over the top of the pane tree (`ContentView.swift`, in `windowContent`
via `.overlay(alignment: .top) { WindowDragStripBar(...) }`). It sits **in front of** the
pane content *and* the in-content tab strip that occupies the window's top edge.

Clicks are handled: `WindowDragView.hitTest` returns `nil` when a left/right mouse-down
lands on a tab (it forward-checks `TabDragAreaView.containsTab(atWindowPoint:)`), so the
tab wins selection / its context menu while empty strip background still drags the window.

**Hover is not handled**, and cannot be fixed with the same `hitTest` trick, because
clicks and hover use different dispatch subsystems:

- **Clicks** → `hitTest`, a single-winner top-down search. Returning `nil` lets the search
  continue to the tab beneath. Clean.
- **Hover** → `NSTrackingArea` (mouseEntered/Exited). SwiftUI's `.onHover` on
  `WindowDragStripBar` installs a tracking area on the SwiftUI container that wraps the
  strip — a *different* backing view from the `WindowDragView` whose `hitTest` we override.
  That tracking area is frontmost across the whole 20pt band, so it swallows hover
  regardless of what `WindowDragView.hitTest` returns. The tab's / X-button's own
  `.onHover` sits beneath it and never fires.

The only reliable way to let hover reach a tab is for the overlay to **not physically
cover** that tab's rect. No covering view ⇒ no tracking coverage ⇒ the view beneath gets
the hover (and the click) naturally, with no yielding logic at all.

## Goal

Reshape the drag overlay so its interactive geometry is the top band **minus the tab-
button and close-(X)-button rects**. Result:

- Over empty tab-strip background and over pane content → overlay present, frontmost →
  window drag, double-click zoom, and right-click window menu keep working (unchanged).
- Over a tab button or its X → overlay has a hole → hover **and** clicks reach the tab
  with no `hitTest` gymnastics. The tab's own hover/pressed feedback works.

This preserves every current behavior and additionally makes the tab region hover-live.

## What data we need

The tab-button and close-button rects are already measured:

- `TabBarView` collects `tabFrames` and `closeButtonFrames` (see `TabBar.swift`, the
  `TabFramePreference` / `@State private var tabFrames` plumbing) and hands them to
  `TabDragAreaView` via `TabDragArea`.
- `TabDragAreaView` already converts them for the click-yield path
  (`containsTab(atWindowPoint:)`), so the geometry and the y-up/y-down flip are solved
  there and can be reused as the reference implementation.

For the overlay we need those rects **in the drag overlay's own coordinate space**,
aggregated across every tab strip that touches the top band (a single pane, or each
top-edge pane in a split). The union of those rects is the set of holes.

### Getting the rects to the overlay

The overlay is a single window-level view; the tab strips are per-pane and deeper in the
tree. Options, cheapest first:

1. **SwiftUI preference key up to `windowContent`.** Have each tab strip publish its tab +
   close-button rects (in a shared coordinate space, e.g. `.named("windowContent")` via a
   `coordinateSpace`) through a new preference. `windowContent` collects the union and
   passes it into `WindowDragStripBar`. This keeps everything in SwiftUI space and avoids
   AppKit coordinate conversions. Preferred.
2. **Query AppKit at hit/track time.** Mirror the existing `containsTab` walk: from the
   overlay, walk `window.contentView` for `TabDragAreaView`s and ask each for its rects.
   Works but keeps the cross-view coupling `hitTest` already has, and needs y-flip care.

Go with (1) unless the preference plumbing proves awkward.

## Implementation steps

1. **Publish tab-button + close-button rects** from each tab strip into a coordinate space
   shared with `windowContent` (new preference key, resolved in the same space the overlay
   lives in). Include close-button rects so the X stays hover-live.
2. **Compute the hole set** in `windowContent` (union of all published rects, clipped to
   the overlay's 20pt band) and pass it to `WindowDragStripBar`.
3. **Reshape the overlay's interactive region** to `band − holes`. Two viable shapes:
   - SwiftUI-native: apply `.contentShape(...)` with an even-odd `Path` (outer band rect
     with the hole rects subtracted). `.contentShape` governs both hit-testing and where
     `.onHover` fires, so holes become transparent to *both* clicks and hover in one move.
   - AppKit: give `WindowDragView` a tracking area / `hitTest` that excludes the hole
     rects for **all** event types, and shape the drag highlight the same way. More code;
     only needed if the SwiftUI path can't express the drag/`performDrag` handoff cleanly.
   Prefer the SwiftUI `.contentShape` approach; keep `WindowDragView` for the actual
   `performDrag` / double-click / right-click behavior.
4. **Rework the hover highlight.** Today the 4pt highlight is driven by `.onHover` on the
   whole band. Move it onto the hole-punched shape so it (a) doesn't light up over a tab
   and (b) actually reflects the draggable region. If the highlight is purely cosmetic and
   the design is fine without it over tabs, this falls out of step 3 for free.
5. **Simplify the click path.** Once the overlay physically excludes tab rects, the
   `containsTab` forward-check in `WindowDragView.hitTest` becomes redundant for tabs and
   can be dropped (or reduced to just the empty-background drag decision). Confirm the
   `TabDragAreaView` left-click path still receives the clicks it expects.

## Edge cases to cover

- **Splits.** A vertical split puts two tab strips across the top; a horizontal split puts
  only the top pane's strip at the window edge. The hole set must aggregate across exactly
  the strips overlapping the 20pt band, and update as the split layout changes.
- **Live tab layout.** Tab add/remove/reorder, scrolling the strip, and width changes move
  the rects. The holes must track `tabFrames` reactively (the preference approach handles
  this; an AppKit cache must invalidate on `apply(_:)`).
- **Coordinate flip.** SwiftUI rects are y-down; `WindowDragView`/`TabDragAreaView` are
  y-up. If any AppKit conversion is involved, reuse the flip already in
  `containsTab(atWindowPoint:)` / `swiftUIPoint(fromWindow:)`.
- **Traffic-light inset.** The top-left region is already inset for the traffic lights via
  `windowObstructions`; make sure holes and the drag band compose correctly with that
  inset and don't reintroduce a dead zone.
- **Drag start over a hole edge.** A press that starts on empty background but drags across
  a tab hole must keep dragging — `performDrag`'s nested loop owns the mouse once started,
  so this should already hold; verify.

## Testing checklist

- Hover a tab in the top-edge strip → tab hover highlight appears; hover its X → X
  highlights. (The core fix.)
- Hover empty strip background → drag highlight appears (if retained); cursor is the drag
  affordance.
- Click a tab → selects; right-click a tab → tab context menu; click+drag empty background
  → window moves; double-click empty background → zoom/restore; right-click empty
  background → window menu.
- Repeat under vertical and horizontal splits, and while scrolling a crowded tab strip.
- Drag the window by the top edge while starting the press over empty background near a
  tab — drag should not be interrupted crossing the tab hole.

## Relation to Option B (consolidation)

Option A keeps the separate window-drag overlay and only reshapes it. If the invariant
"the window's top edge is always covered by a tab strip" holds, a later, larger cleanup
(Option B) could fold window-drag + double-click zoom + right-click menu into the tab
strip's empty-area handling and delete `WindowDragStripBar` entirely, removing the
cross-view coupling (`WindowDragView` ↔ `TabDragAreaView.containsTab`). A is the low-risk
step; B is the eventual single-owner design. The rect-publishing plumbing added for A is
reusable if B is pursued.
