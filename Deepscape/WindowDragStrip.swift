//
//  WindowDragStrip.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

/// One interactive region carved out of the window-drag band: its rect (in the shared
/// "windowContent" space) and the corner radius of its shape, so the cutout matches the
/// control it exposes — a capsule tab (radius = half its shorter side), a rounded address
/// field, or a near-square nav button. Hit-testing and the drawn cutout share this radius.
/// Any control that can surface under the window's top edge declares one via
/// `.titleBarInteractive(cornerRadius:)`; the strip knows nothing about who published it.
struct DragStripCutout: Equatable {
    var rect: CGRect
    var cornerRadius: CGFloat
}

class WindowDragView: NSView {
    var contextMenu: NSMenu?

    /// Interactive regions under the band, in the shared "windowContent" SwiftUI space (y-down,
    /// origin at the band's top-left — the same space `bounds` maps to after the flip below).
    /// Where the pointer lands in one, `hitTest` returns nil for *every* event type, so the
    /// strip is physically transparent there and the control beneath receives hover and clicks.
    /// Updated from SwiftUI as the layout changes.
    var holes: [DragStripCutout] = [] {
        didSet { reevaluateHover() }
    }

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

    /// The window frame captured the moment we expanded to full screen, so a
    /// second double-click can restore it. We track this ourselves rather than
    /// using NSWindow.zoom(_:) because AppKit's zoom bookkeeping is corrupted by
    /// macOS's own edge/toolbar double-click resizing — it can silently record a
    /// full-screen frame as the "restore" frame, leaving nothing to collapse to.
    private var preExpandFrame: NSRect?

    // Return false so AppKit does not auto-move the window on mouse-down and
    // instead delivers mouseDown to us — otherwise we could never detect the
    // double-click. We perform the drag manually via performDrag(with:).
    override var mouseDownCanMoveWindow: Bool { false }

    // The strip is overlaid on top of the pane content, so it covers the tab bar that sits
    // in the window's top edge. Where a tab sits beneath us we must be transparent — not just
    // to clicks (so the tab selects / shows its menu) but to hover too (so the tab and its X
    // light up). A tracking area / .contentShape can't do this: SwiftUI routes the
    // representable's pointer events through this AppKit hitTest, which is frontmost across
    // the whole band. So punch the tab pills out here for *every* event type: over a hole we
    // return nil and the tab beneath receives the event; empty parts still return self, so
    // dragging, double-click zoom, and the window menu keep working. The holes are the same
    // scroll-aware cutouts the overlay draws, so a click over a scrolled-away (clipped) tab
    // correctly stays with the strip — no separate, clip-unaware tab lookup is needed.
    /// While true, `hitTest` returns nil across the whole band, so the re-posted click events
    /// in `forwardClickThrough` fall through to the view beneath. Set briefly during forwarding.
    private var clickThrough = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        let normal = super.hitTest(point)
        guard normal === self else { return normal }
        // While forwarding a click, the whole band is transparent so the re-posted press/release
        // reach the view beneath instead of us.
        if clickThrough { return nil }
        // This view's SwiftUI-space point (y-down, origin at the band's top-left).
        let local = convert(point, from: superview)
        let sp = CGPoint(x: local.x, y: bounds.height - local.y)
        return isInHole(sp) ? nil : normal
    }

    override func mouseDown(with event: NSEvent) {
        // Double-click expands the window to fill the screen and collapses it
        // back to the remembered frame, matching macOS title-bar behavior.
        if event.clickCount == 2 {
            toggleExpansion()
            return
        }
        guard let window else { return }

        // Distinguish a click from a drag on the active band: a press that lifts in place is
        // forwarded as a click to the layer beneath, while a press that moves drags the window.
        trackDragOrClick(from: event, in: window)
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
    private func trackDragOrClick(from mouseDown: NSEvent, in window: NSWindow) {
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
                // It may be the first half of a double-click (expand/collapse the window). We must
                // decide that HERE: once we forward the click beneath, the band goes transparent
                // (clickThrough) and the second press falls through to the view underneath instead
                // of reaching `mouseDown`, so the old `clickCount == 2` path can't see it. So peek
                // up to the double-click interval for a second press the window server counts as a
                // double-click; if it comes, consume it and toggle expansion, forwarding neither
                // click. Otherwise it's a lone click — forward it beneath.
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
    /// highlight left from the page having moved under a stationary pointer. The band is made
    /// click-transparent for the moment of delivery, otherwise the strip's hitTest would
    /// swallow the event before it reaches the web view.
    ///
    /// `completion` runs once the posted mouse-move has been delivered (the same point the
    /// click-through window closes), so a caller can order work — e.g. removing the drag shield —
    /// strictly *after* the nudge lands, rather than racing it.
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
        clickThrough = true
        NSApp.postEvent(moved, atStart: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.clickThrough = false
            completion?()
        }
    }

    /// Make the band click-transparent and re-post the press/release so the system routes them
    /// to the view beneath the strip (a tab, the web view, …), yielding a real click there. The
    /// band is restored to its draggable state shortly after the events drain.
    private func forwardClickThrough(down: NSEvent, up: NSEvent) {
        clickThrough = true
        // atStart:true pushes to the front of the queue; posting up first then down leaves down
        // ahead of up, so the beneath-view sees press-then-release.
        NSApp.postEvent(up, atStart: true)
        NSApp.postEvent(down, atStart: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.clickThrough = false
        }
    }

    private func toggleExpansion() {
        guard let window else { return }
        if let saved = preExpandFrame {
            // Collapse back to the frame captured before we expanded.
            preExpandFrame = nil
            window.setFrame(saved, display: true, animate: true)
        } else {
            // Save the current frame explicitly, then expand. Capturing it only
            // here (not on arbitrary geometry changes) keeps the restore target
            // correct even if the window was resized between clicks.
            let target = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
            preExpandFrame = window.frame
            window.setFrame(target, display: true, animate: true)
        }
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

    /// Whether `sp` (this view's SwiftUI space) falls inside any punched-out cutout.
    private func isInHole(_ sp: CGPoint) -> Bool {
        holes.contains { roundedRectContains($0.rect, $0.cornerRadius, sp) }
    }

    private func updateHover(at windowPoint: NSPoint) {
        let local = convert(windowPoint, from: nil)
        guard bounds.contains(local), bounds.height > 0 else { setProximity(0); return }
        // Top-origin y within the band: 0 at the top edge, `bounds.height` at the bottom.
        let sp = CGPoint(x: local.x, y: bounds.height - local.y)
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
    /// Reports the pointer's proximity to the top edge over the draggable region (band minus
    /// holes) back to SwiftUI: 1 at the edge, 0 at the band bottom / over a hole / off-band.
    var onProximityChanged: ((CGFloat) -> Void)?

    func makeNSView(context: Context) -> WindowDragView {
        let view = WindowDragView()
        view.contextMenu = menu
        view.onProximityChanged = onProximityChanged
        view.holes = holes
        return view
    }

    func updateNSView(_ nsView: WindowDragView, context: Context) {
        nsView.contextMenu = menu
        nsView.onProximityChanged = onProximityChanged
        nsView.holes = holes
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

extension DragStripCutout {
    /// The corner radius actually drawn/hit-tested — clamped to half the shorter side, so a
    /// large radius yields a capsule and never over-rounds a small control.
    var effectiveRadius: CGFloat { min(cornerRadius, min(rect.width, rect.height) / 2) }

    /// Append this cutout's rounded rect to `path` (a no-op for a degenerate rect). Shared by
    /// the band shape and the hover highlight so both draw the identical cutout.
    func addPath(to path: inout Path) {
        guard rect.width > 0, rect.height > 0 else { return }
        let r = effectiveRadius
        path.addRoundedRect(in: rect, cornerSize: CGSize(width: r, height: r))
    }
}

/// Whether `point` lies inside the rounded rectangle `rect` with corner radius `radius`
/// (clamped to half the shorter side — so a large radius yields a capsule / horizontal pill).
/// Shared by the drag view's hit-testing and mirrors what `HolePunchedBand` draws, so the
/// transparent region and the visible cutout coincide.
func roundedRectContains(_ rect: CGRect, _ radius: CGFloat, _ point: CGPoint) -> Bool {
    guard rect.width > 0, rect.height > 0, rect.contains(point) else { return false }
    let r = min(radius, min(rect.width, rect.height) / 2)
    // Nearest point on the rect inset by r (the rounded rect's straight core); within r of it ⇒ in.
    let cx = min(max(point.x, rect.minX + r), rect.maxX - r)
    let cy = min(max(point.y, rect.minY + r), rect.maxY - r)
    let dx = point.x - cx, dy = point.y - cy
    return dx * dx + dy * dy <= r * r
}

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
        WindowDragStrip(menu: menu, holes: holes, onProximityChanged: { proximity = $0 })
            .frame(height: Self.bandHeight)
            // When the "Visualize draggable area and drag overlays" debug setting is on, paint
            // the draggable region a semitransparent blue so the pill cutouts are visible (the
            // holes show through as gaps in the blue band). Clipped to the band, since each
            // capsule extends below it (the pill is taller than the band).
            .overlay {
                if AppSettings.shared.visualizeDragArea.boolValue {
                    shape.fill(Color.blue.opacity(0.3), style: HolePunchedBand.fillStyle)
                        .clipped()
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                // Hover highlight: a 2pt bar along the top edge, painted over the draggable
                // band only — the tab pills are punched out so they never light up, and the
                // bar fades to transparent at the left/right window edges like the split-pane
                // dividers (shared `FadingLine`).
                FadingLine(
                    axis: .horizontal,
                    color: AppSettings.shared.globalTheme.color("colors.selectionBg"),
                    // Twice the dividers' fade — a longer taper across the wide window edge.
                    fade: 48,
                    holes: holes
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
