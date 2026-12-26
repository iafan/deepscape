//
//  WindowDragStrip.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

// `DragStripCutout` (the value type this strip consumes) lives in `DragStripCutout.swift`,
// so it can be shared with the producers and the DeepscapePreview target.

class WindowDragView: NSView {
    var contextMenu: NSMenu?

    /// Interactive regions under the band, in the shared "windowContent" SwiftUI space (y-down,
    /// origin at the band's top-left — the same space `bounds` maps to after the flip below).
    /// Where the pointer lands in one, `hitTest` returns nil, so the strip is physically
    /// transparent there and the control beneath receives hover and clicks. Right-clicks are the
    /// exception: they pass only to a control with its own menu (`hasContextMenu`).
    /// Updated from SwiftUI as the layout changes.
    var holes: [DragStripCutout] = [] {
        didSet { reevaluateHover() }
    }

    /// Regions (same space as `holes`) that drag the window like the rest of the band, but whose
    /// clicks go to the control beneath the moment the button lifts. The double-click wait
    /// doesn't apply there, so a double-click is the control's too.
    var instantClickRegions: [DragStripCutout] = []

    /// Reports how close the pointer is to the window's top edge while over the *draggable*
    /// part of the band (inside the band, outside every hole): 1 at the very top edge, ramping
    /// to 0 at the band's bottom, and 0 whenever the pointer is over a hole or off the band.
    /// Drives the SwiftUI hover highlight's opacity from AppKit — a SwiftUI `.onHover` here
    /// would install a full-band tracking region that both occludes the tab's own hover and
    /// lights the strip over holes, which is exactly what we're avoiding.
    var onProximityChanged: ((CGFloat) -> Void)?

    /// Last reported proximity, so we only fire `onProximityChanged` on an actual change.
    private var proximity: CGFloat = 0
    private var trackingArea: NSTrackingArea?

    /// Where the window sat before it last expanded to fill its display, so a second
    /// double-click (or a drag, see `collapseForDrag`) can restore it. We track this ourselves rather than using NSWindow.zoom(_:)
    /// because AppKit's zoom bookkeeping is corrupted by macOS's own edge/toolbar double-click
    /// resizing — it can silently record a full-screen frame as the "restore" frame, leaving
    /// nothing to collapse to. Kept as a placement (percentages of the display) so it restores
    /// the same relative geometry after a resolution change.
    private var preExpandPlacement: WindowPlacement?

    // Return false so AppKit does not auto-move the window on mouse-down and
    // instead delivers mouseDown to us — otherwise we could never detect the
    // double-click. We perform the drag manually via performDrag(with:).
    override var mouseDownCanMoveWindow: Bool { false }

    /// The events this view re-posted for the view beneath it: a forwarded click's press and
    /// release (`forwardClickThrough`) or the hover nudge's mouse-move (`nudgeHover`). The band
    /// is transparent only while AppKit dispatches one of these, so the transparency ends with
    /// the event itself rather than on a timer, which can't fire while posted events keep the
    /// queue full.
    private var reposted: [NSEvent] = []

    /// Whether `event` is one this view re-posted. Compared by type first: `eventNumber` is
    /// defined only for mouse events and raises for any other kind.
    private func isReposted(_ event: NSEvent?) -> Bool {
        guard let event else { return false }
        return reposted.contains {
            $0.type == event.type && $0.timestamp == event.timestamp
                && $0.eventNumber == event.eventNumber
        }
    }

    // The strip is overlaid on top of the pane content, so it covers the tab bar that sits
    // in the window's top edge. Where a tab sits beneath us we must be transparent — not just
    // to clicks (so the tab selects / shows its menu) but to hover too (so the tab and its X
    // light up). A tracking area / .contentShape can't do this: SwiftUI routes the
    // representable's pointer events through this AppKit hitTest, which is frontmost across
    // the whole band. So punch the tab pills out here for hover and clicks alike: over a hole we
    // return nil and the tab beneath receives the event; empty parts still return self, so
    // dragging, double-click zoom, and the window menu keep working. The holes are the same
    // scroll-aware cutouts the overlay draws, so a click over a scrolled-away (clipped) tab
    // correctly stays with the strip — no separate, clip-unaware tab lookup is needed.
    // A right-click over a hole whose control has no menu of its own (a nav button, a divider)
    // stays with the strip, which opens the window menu.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let normal = super.hitTest(point)
        guard normal === self else { return normal }
        if isReposted(NSApp.currentEvent) { return nil }
        let sp = swiftUIPoint(convert(point, from: superview))
        let isRightClick = NSApp.currentEvent?.type == .rightMouseDown
        let passesThrough = holes.contains { (!isRightClick || $0.hasContextMenu) && $0.contains(sp) }
        return passesThrough ? nil : normal
    }

    override func mouseDown(with event: NSEvent) {
        // A forwarded press that lands back on the band is dropped: forwarding it again would
        // re-post it ahead of every other event, and it would come back forever — the main
        // thread spinning at full CPU with the app unresponsive.
        if isReposted(event) {
            sessionLog("WindowDragView: dropped a forwarded press that landed back on the strip")
            return
        }
        let clicksInstantly = isInInstantClickRegion(swiftUIPoint(convert(event.locationInWindow, from: nil)))
        // Double-click expands the window to fill the screen and collapses it
        // back to the remembered frame, matching macOS title-bar behavior.
        if event.clickCount == 2, !clicksInstantly {
            toggleExpansion()
            return
        }
        guard let window else { return }

        // Distinguish a click from a drag on the active band: a press that lifts in place is
        // forwarded as a click to the layer beneath, while a press that moves drags the window.
        trackDragOrClick(from: event, in: window, clicksInstantly: clicksInstantly)
    }

    /// Track the mouse from the initial press: if it moves past `DRAG_CLICK_THRESHOLD` treat
    /// the gesture as a window drag; if it lifts within the threshold treat it as a click and
    /// forward it to the layer beneath the strip. Runs a modal peek loop only until the gesture
    /// is *classified*, then hands off.
    ///
    /// We classify click-vs-drag ourselves by PEEKING (`dequeue: false`) at pending events, so
    /// the live stream is intact when we hand the drag to the system. Once movement clears the
    /// threshold the system drives the drag (`performDrag`), preserving native snapping, Spaces
    /// and screen-edge behavior. `performWindowDragWithEvent` transfers tracking to the window
    /// server and returns immediately (it does *not* block until mouse-up), so the drag's end is
    /// detected out of band via a `.leftMouseUp` monitor — see `beginSystemDrag`.
    ///
    /// `clicksInstantly` forwards a click right at the release, without watching for a
    /// double-click (see `instantClickRegions`).
    private func trackDragOrClick(from mouseDown: NSEvent, in window: NSWindow, clicksInstantly: Bool) {
        // Measure the click-vs-drag threshold against the live global cursor (`NSEvent.mouseLocation`),
        // NOT the drag event's `locationInWindow`. During some drags WebKit/the window server leaves
        // the event's window-relative location frozen while the pointer actually moves — the cursor
        // can travel tens of points while `locationInWindow` stays pinned at ~1pt, so a threshold read
        // from it never trips and the drag (and its shield) never starts. The global cursor position
        // tracks the true pointer in every case, and is stable under window motion besides.
        let startGlobal = NSEvent.mouseLocation
        while let peek = NSApp.nextEvent(matching: [.leftMouseUp, .leftMouseDragged],
                                         until: .distantFuture,
                                         inMode: .eventTracking,
                                         dequeue: false) {
            switch peek.type {
            case .leftMouseDragged:
                let global = NSEvent.mouseLocation
                if hypot(global.x - startGlobal.x, global.y - startGlobal.y) > DRAG_CLICK_THRESHOLD {
                    // Past the threshold: it's a drag. Consume this event and hand it to the
                    // system drag (which resyncs to the live pointer anyway).
                    let drag = NSApp.nextEvent(matching: [.leftMouseDragged], until: .distantFuture,
                                               inMode: .eventTracking, dequeue: true) ?? peek
                    beginSystemDrag(with: drag, in: window)
                    return
                }
                // Sub-threshold: consume this event and keep waiting for more movement / release.
                _ = NSApp.nextEvent(matching: [.leftMouseDragged], until: .distantFuture,
                                    inMode: .eventTracking, dequeue: true)
            case .leftMouseUp:
                // Released within the threshold: a click. Consume the up.
                let up = NSApp.nextEvent(matching: [.leftMouseUp], until: .distantFuture,
                                         inMode: .eventTracking, dequeue: true) ?? peek
                if clicksInstantly {
                    forwardClickThrough(down: mouseDown, up: up)
                    return
                }
                // It may be the first half of a double-click (expand/collapse the window), which has
                // to be decided before forwarding: a forwarded first click would already have
                // reached the view beneath. So peek up to the double-click interval for a second
                // press the window server counts as a double-click; if it comes, consume it and
                // toggle expansion, forwarding neither click. Otherwise it's a lone click — forward
                // it beneath.
                if let second = NSApp.nextEvent(matching: [.leftMouseDown],
                                                until: Date(timeIntervalSinceNow: NSEvent.doubleClickInterval),
                                                inMode: .eventTracking, dequeue: false),
                   second.clickCount >= 2 {
                    _ = NSApp.nextEvent(matching: [.leftMouseDown], until: .distantFuture,
                                        inMode: .eventTracking, dequeue: true)
                    toggleExpansion()
                } else {
                    forwardClickThrough(down: mouseDown, up: up)
                }
                return
            default:
                return
            }
        }
    }

    // Monitors that detect the end of a system window drag (its mouse-up). Non-nil only while a
    // drag is in flight.
    private var dragEndLocalMonitor: Any?
    private var dragEndGlobalMonitor: Any?

    /// Raise the shield and hand the drag to the window server. Because `performWindowDragWithEvent`
    /// returns immediately (the server tracks the drag), the mouse-up won't come back through our
    /// normal event handling — so we watch for it with local + global `.leftMouseUp` monitors and
    /// tear the shield down (and nudge hover) when either fires. Two monitors because the up may
    /// be delivered to us (local) or consumed by the server (global); whichever fires first wins,
    /// the other is a no-op.
    private func beginSystemDrag(with event: NSEvent, in window: NSWindow) {
        let ids = Self.visibleSurfaceIDs(in: window)
        SurfaceRegistry.shared.setDragShield(true, surfaceIDs: ids)
        // The window is kept non-movable so a tab press can't drag it (see
        // WindowManager.createWindow). This strip *is* the sanctioned move handle, so re-enable
        // movement just for this drag and restore it when the drag ends. `performDrag` returns
        // immediately (the server tracks the move), so the restore can't sit inline after it —
        // it has to ride the same mouse-up `finish` that drops the shield. Leaving it `true`
        // would re-arm the window server's hijack of tab press-drags after the first move.
        let wasMovable = window.isMovable
        window.isMovable = true

        removeDragEndMonitors()
        let finish: () -> Void = { [weak self] in
            guard let self, self.dragEndLocalMonitor != nil || self.dragEndGlobalMonitor != nil else { return }
            self.removeDragEndMonitors()
            window.isMovable = wasMovable
            // Nudge first, then drop the shield *after the nudge has been delivered* (via the
            // completion): recomputing hover while the shield still owns the pointer means
            // removing it leaves no fresh hover event to highlight a stray element. Removing
            // first — or racing the nudge — produced one parasitic highlight at the drag's end.
            self.nudgeHover(in: window) {
                // Extra settle time after the nudge lands before dropping the shield, so any
                // hover recompute from the nudge is fully done under the shield.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    SurfaceRegistry.shared.setDragShield(false, surfaceIDs: ids)
                }
            }
        }
        dragEndLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { event in
            finish(); return event
        }
        dragEndGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { _ in
            finish()
        }

        collapseForDrag(window)
        window.performDrag(with: event)
    }

    private func removeDragEndMonitors() {
        if let m = dragEndLocalMonitor { NSEvent.removeMonitor(m); dragEndLocalMonitor = nil }
        if let m = dragEndGlobalMonitor { NSEvent.removeMonitor(m); dragEndGlobalMonitor = nil }
    }

    /// The visible surface ids of the window controller hosting `window` (empty if none),
    /// used to scope the drag shield to just this window's on-screen surfaces.
    private static func visibleSurfaceIDs(in window: NSWindow) -> [UUID] {
        WindowController.allControllers.first { $0.window === window }?.visibleSurfaceIDs ?? []
    }

    /// Nudge WebKit to recompute hover after a drag: synthesize a mouse-moved at the true
    /// current cursor position so WebKit re-runs its hit-test and clears/updates the stale
    /// highlight left from the page having moved under a stationary pointer. The band is
    /// transparent to the posted move (`reposted`), otherwise the strip's hitTest would swallow
    /// it before it reaches the web view.
    ///
    /// `completion` runs shortly after the posted mouse-move has been delivered, so a caller can
    /// order work — e.g. removing the drag shield — strictly *after* the nudge lands, rather
    /// than racing it.
    private func nudgeHover(in window: NSWindow, then completion: (() -> Void)? = nil) {
        let loc = window.mouseLocationOutsideOfEventStream
        guard let moved = NSEvent.mouseEvent(with: .mouseMoved,
                                             location: loc,
                                             modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber,
                                             context: nil,
                                             eventNumber: 0,
                                             clickCount: 0,
                                             pressure: 0) else { completion?(); return }
        reposted = [moved]
        NSApp.postEvent(moved, atStart: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { completion?() }
    }

    /// Re-post the press/release with the band transparent to them (`reposted`), so the system
    /// routes them to the view beneath the strip (a tab, the web view, …), yielding a real click
    /// there.
    private func forwardClickThrough(down: NSEvent, up: NSEvent) {
        reposted = [down, up]
        // atStart:true pushes to the front of the queue; posting up first then down leaves down
        // ahead of up, so the beneath-view sees press-then-release.
        NSApp.postEvent(up, atStart: true)
        NSApp.postEvent(down, atStart: true)
    }

    private func toggleExpansion() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        // Expanded is a geometry, not a flag: the window is expanded exactly while it sits at
        // `WindowPlacement.filling` on its current display, so once it's moved or resized the
        // double-click expands it where it is rather than restoring a frame from before.
        // Comparing percentages keeps an expanded window expanded across a resolution change.
        if WindowPlacement(frame: window.frame, on: screen).isFilling {
            window.setFrame(takeRestoreFrame(on: screen), display: true, animate: true)
        } else {
            preExpandPlacement = WindowPlacement(frame: window.frame, on: screen)
            window.setFrame(WindowPlacement.filling.frame(on: screen), display: true, animate: true)
        }
    }

    /// Dragging an expanded window ends the expansion, the way macOS releases a filled or
    /// tiled window: as the drag begins the window returns to its pre-expand size, keeping the
    /// grabbed point under the pointer — horizontally in proportion to the width, vertically at
    /// the same distance below the top edge (the grab is always within the top band). Done here
    /// rather than left to macOS, which otherwise snaps the window to its pre-fill size only on
    /// drop, wherever the pointer happens to sit.
    private func collapseForDrag(_ window: NSWindow) {
        guard let screen = window.screen,
              WindowPlacement(frame: window.frame, on: screen).isFilling else { return }
        let old = window.frame
        let size = takeRestoreFrame(on: screen).size
        let pointer = NSEvent.mouseLocation
        let fractionX = (pointer.x - old.minX) / old.width
        let fromTop = old.maxY - pointer.y
        window.setFrame(NSRect(x: pointer.x - fractionX * size.width,
                               y: pointer.y + fromTop - size.height,
                               width: size.width, height: size.height),
                        display: true)
    }

    /// The frame an expanded window collapses to on `screen`, consuming the remembered
    /// placement. A window that arrived expanded (a restored session) has none, so it takes the
    /// default window geometry from settings.
    private func takeRestoreFrame(on screen: NSScreen) -> NSRect {
        defer { preExpandPlacement = nil }
        return (preExpandPlacement ?? WindowPlacement()).frame(on: screen)
    }

    override func rightMouseDown(with event: NSEvent) {
        if let contextMenu {
            NSMenu.popUpContextMenu(contextMenu, with: event, for: self)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    // MARK: Hover tracking (hole-aware, geometry-based)

    // A single tracking area over the whole band. It fires on geometry, independent of
    // `hitTest`, so we still see the pointer while it's over a hole — and report "not
    // hovering" there. `mouseMoved` is what lets us flip the highlight as the pointer
    // crosses between the draggable band and a tab hole without leaving the band.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let ta = NSTrackingArea(rect: bounds,
                                options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp],
                                owner: self, userInfo: nil)
        addTrackingArea(ta)
        trackingArea = ta
        reevaluateHover()
    }

    override func mouseEntered(with event: NSEvent) { updateHover(at: event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { updateHover(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { setProximity(0) }

    /// A point in this view's AppKit (y-up) coordinates, flipped into the SwiftUI space (y-down,
    /// origin at the band's top-left) the cutouts are published in.
    private func swiftUIPoint(_ local: NSPoint) -> CGPoint {
        CGPoint(x: local.x, y: bounds.height - local.y)
    }

    /// Whether `sp` (this view's SwiftUI space) falls inside any punched-out cutout.
    private func isInHole(_ sp: CGPoint) -> Bool {
        holes.contains { $0.contains(sp) }
    }

    /// Whether `sp` (this view's SwiftUI space) falls inside a draggable region with instant clicks.
    private func isInInstantClickRegion(_ sp: CGPoint) -> Bool {
        instantClickRegions.contains { $0.contains(sp) }
    }

    private func updateHover(at windowPoint: NSPoint) {
        let local = convert(windowPoint, from: nil)
        guard bounds.contains(local), bounds.height > 0 else { setProximity(0); return }
        // Top-origin y within the band: 0 at the top edge, `bounds.height` at the bottom.
        let sp = swiftUIPoint(local)
        guard !isInHole(sp) else { setProximity(0); return }
        setProximity(max(0, min(1, 1 - sp.y / bounds.height)))
    }

    /// Recompute proximity against the live pointer — used when the holes change under a
    /// stationary cursor (a tab appearing/disappearing beneath the pointer).
    private func reevaluateHover() {
        guard let window else { return }
        updateHover(at: window.mouseLocationOutsideOfEventStream)
    }

    private func setProximity(_ value: CGFloat) {
        guard value != proximity else { return }
        proximity = value
        onProximityChanged?(value)
    }
}

struct WindowDragStrip: NSViewRepresentable {
    var menu: NSMenu?
    /// Regions to punch out of the strip (band coordinate space) — see `WindowDragView.holes`.
    var holes: [DragStripCutout] = []
    /// Draggable regions with instant clicks — see `WindowDragView.instantClickRegions`.
    var instantClickRegions: [DragStripCutout] = []
    /// Reports the pointer's proximity to the top edge over the draggable region (band minus
    /// holes) back to SwiftUI: 1 at the edge, 0 at the band bottom / over a hole / off-band.
    var onProximityChanged: ((CGFloat) -> Void)?

    func makeNSView(context: Context) -> WindowDragView {
        let view = WindowDragView()
        view.contextMenu = menu
        view.onProximityChanged = onProximityChanged
        view.holes = holes
        view.instantClickRegions = instantClickRegions
        return view
    }

    func updateNSView(_ nsView: WindowDragView, context: Context) {
        nsView.contextMenu = menu
        nsView.onProximityChanged = onProximityChanged
        nsView.holes = holes
        nsView.instantClickRegions = instantClickRegions
    }
}

/// The top 20pt band with the interactive regions cut out of it: a full-band rectangle
/// plus each hole wound in the opposite direction, so under either fill rule the holes
/// read as cutouts (they subtract from the band). Used to render the band (the debug fill
/// and the hover highlight mask); the interactive transparency over holes is handled in
/// `WindowDragView.hitTest`, not by this shape. Holes are given in the band's own coordinate
/// space (its top-left origin), which equals the shared "windowContent" space the cutouts
/// are published in.
struct HolePunchedBand: Shape {
    /// Full cutout rects (not clipped to the band), each with its corner radius, so the cutout
    /// matches the control exactly even though the band only covers the control's top portion
    /// (the extra is clipped away when the shape is drawn).
    var holes: [DragStripCutout]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        for hole in holes { hole.addPath(to: &path) }
        return path
    }

    /// Even-odd, so the rounded-rect subpaths punch holes in the outer band regardless of winding.
    static let fillStyle = FillStyle(eoFill: true)
}

// The `DragStripCutout` geometry helpers (`effectiveRadius`, `addPath`, `contains`) live in
// `DragStripCutout.swift`, shared by this band and the tab-drag overlay.

/// How far (points) the pointer may move between press and release before the gesture counts
/// as a drag rather than a click.
private let DRAG_CLICK_THRESHOLD: CGFloat = 2

/// The full-width strip along the window's top edge used to drag the window.
/// Highlights a thin bar along its top edge on hover, matching the split-pane
/// dividers, and exposes the window's context menu on right-click.
///
/// Its interactive geometry is the top band **minus** the declared interactive regions: where
/// a control sits under the band a hole is punched, so hover and clicks fall through to the
/// control instead of the strip. `holes` come from `DragStripCutoutPreference` (see
/// ContentView+WindowDrag), already in this band's coordinate space.
struct WindowDragStripBar: View {
    var menu: NSMenu?
    /// Interactive regions under the band, punched out of the drag region.
    var holes: [DragStripCutout] = []
    /// Regions that stay draggable but pass a click on without the double-click wait.
    var instantClickRegions: [DragStripCutout] = []
    /// Pointer proximity to the top edge (1 at the edge, 0 at the band bottom / over a hole /
    /// off-band), reported by `WindowDragView`. Drives the highlight's opacity.
    @State private var proximity: CGFloat = 0

    /// Height of the drag band along the window's top edge. Shared so ContentView clips
    /// the published tab rects to the same band the shape cuts them out of.
    static let bandHeight: CGFloat = 40

    /// The top-edge glow's opacity for the current pointer position, per the "Top edge glow"
    /// setting: `none` never shows it, `simple` shows it at full strength whenever the pointer
    /// is over the draggable band, `proximity` (default) fades it in as the pointer nears the
    /// very top edge. Falls back to proximity for any unknown value.
    private var glowOpacity: CGFloat {
        switch AppSettings.shared.topEdgeGlow.stringValue {
        case "none": return 0
        case "simple": return proximity > 0 ? 1 : 0
        default: return proximity
        }
    }

    var body: some View {
        let shape = HolePunchedBand(holes: holes)
        // No SwiftUI `.onHover`/`.contentShape` here: either would give this overlay a
        // full-band hover region that occludes the tab's own hover and lights the strip over
        // holes. Instead WindowDragView reports proximity (hole-aware) and its `hitTest` makes
        // the strip transparent over holes, so the tab beneath gets hover + clicks naturally.
        WindowDragStrip(menu: menu, holes: holes, instantClickRegions: instantClickRegions,
                        onProximityChanged: { proximity = $0 })
            .frame(height: Self.bandHeight)
            // When the "Visualize draggable area and drag overlays" debug setting is on, paint
            // the draggable region a semitransparent blue so the pill cutouts are visible (the
            // holes show through as gaps in the blue band). Clipped to the band, since each
            // capsule extends below it (the pill is taller than the band).
            .overlay {
                if AppSettings.shared.visualizeDragAreas.boolValue {
                    shape.fill(Color.blue.opacity(0.3), style: HolePunchedBand.fillStyle)
                        .clipped()
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                // Hover highlight: a 2pt bar along the top edge, painted continuously across the
                // whole window edge (over the cutouts too — it's a visual-only, click-through
                // layer) and fading to transparent at the left/right window edges.
                FadingLine(
                    axis: .horizontal,
                    color: AppSettings.shared.globalTheme.color("colors.selectionBg"),
                    // Twice the dividers' fade — a longer taper across the wide window edge.
                    fade: 48
                    // No `holes:` here: the top-edge line paints continuously across the whole
                    // window edge, including over the cutouts. It's a purely visual, click-through
                    // layer (`.allowsHitTesting(false)`), so painting over a cutout doesn't affect
                    // the interactivity the cutout grants the control beneath.
                )
                .frame(height: 2)
                // Opacity follows the "Top edge glow" setting (off / full-on / proximity ramp);
                // the short animation smooths the ramp and fades the bar in/out on enter/leave.
                .opacity(glowOpacity)
                .animation(.easeInOut(duration: 0.1), value: glowOpacity)
                .allowsHitTesting(false)
            }
    }
}
