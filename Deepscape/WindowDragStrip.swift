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

    /// Reports whether the pointer is over the *draggable* part of the band (inside the
    /// band, outside every hole). Drives the SwiftUI hover highlight from AppKit — a SwiftUI
    /// `.onHover` here would install a full-band tracking region that both occludes the tab's
    /// own hover and lights the strip over holes, which is exactly what we're avoiding.
    var onHoverChanged: ((Bool) -> Void)?

    /// Last reported hover state, so we only fire `onHoverChanged` on an actual change.
    private var hovering = false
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
    override func hitTest(_ point: NSPoint) -> NSView? {
        let normal = super.hitTest(point)
        guard normal === self else { return normal }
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
        // The window is kept non-movable so a tab press can't drag it (see
        // WindowManager.createWindow). This strip *is* the sanctioned move handle, so
        // re-enable movement just for the duration of this drag. `performDrag` runs a
        // nested loop until mouse-up, so restoring afterward is safe.
        let wasMovable = window?.isMovable ?? true
        window?.isMovable = true
        window?.performDrag(with: event)
        window?.isMovable = wasMovable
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
    override func mouseExited(with event: NSEvent) { setHover(false) }

    /// Whether `sp` (this view's SwiftUI space) falls inside any punched-out cutout.
    private func isInHole(_ sp: CGPoint) -> Bool {
        holes.contains { roundedRectContains($0.rect, $0.cornerRadius, sp) }
    }

    private func updateHover(at windowPoint: NSPoint) {
        let local = convert(windowPoint, from: nil)
        guard bounds.contains(local) else { setHover(false); return }
        let sp = CGPoint(x: local.x, y: bounds.height - local.y)
        setHover(!isInHole(sp))
    }

    /// Recompute hover against the live pointer — used when the holes change under a
    /// stationary cursor (a tab appearing/disappearing beneath the pointer).
    private func reevaluateHover() {
        guard let window else { return }
        updateHover(at: window.mouseLocationOutsideOfEventStream)
    }

    private func setHover(_ value: Bool) {
        guard value != hovering else { return }
        hovering = value
        onHoverChanged?(value)
    }
}

struct WindowDragStrip: NSViewRepresentable {
    var menu: NSMenu?
    /// Regions to punch out of the strip (band coordinate space) — see `WindowDragView.holes`.
    var holes: [DragStripCutout] = []
    /// Reports hover over the draggable region (band minus holes) back to SwiftUI.
    var onHoverChanged: ((Bool) -> Void)?

    func makeNSView(context: Context) -> WindowDragView {
        let view = WindowDragView()
        view.contextMenu = menu
        view.onHoverChanged = onHoverChanged
        view.holes = holes
        return view
    }

    func updateNSView(_ nsView: WindowDragView, context: Context) {
        nsView.contextMenu = menu
        nsView.onHoverChanged = onHoverChanged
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

/// Debug aid: when true, the draggable region (the band minus the tab cutouts) is painted a
/// semitransparent blue so the pill cutouts are visible. Off by default.
private let DEBUG_SHOW_WINDOW_DRAG_AREA = false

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
    @State private var hovered = false

    /// Height of the drag band along the window's top edge. Shared so ContentView clips
    /// the published tab rects to the same band the shape cuts them out of.
    static let bandHeight: CGFloat = 20

    var body: some View {
        let shape = HolePunchedBand(holes: holes)
        // No SwiftUI `.onHover`/`.contentShape` here: either would give this overlay a
        // full-band hover region that occludes the tab's own hover and lights the strip over
        // holes. Instead WindowDragView reports hover (hole-aware) and its `hitTest` makes the
        // strip transparent over holes, so the tab beneath gets hover + clicks naturally.
        WindowDragStrip(menu: menu, holes: holes, onHoverChanged: { hovered = $0 })
            .frame(height: Self.bandHeight)
            // DEBUG: paint the draggable region a semitransparent blue so the pill cutouts
            // are visible (the holes show through as gaps in the blue band). Clipped to the
            // band, since each capsule extends below it (the pill is taller than the band).
            .overlay {
                if DEBUG_SHOW_WINDOW_DRAG_AREA {
                    shape.fill(Color.blue.opacity(0.3), style: HolePunchedBand.fillStyle)
                        .clipped()
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                // Hover highlight: a 4pt bar along the top edge, painted over the draggable
                // band only — the tab pills are punched out so they never light up.
                //
                // Drawn with a Canvas (Core Graphics even-odd fill) rather than a SwiftUI
                // even-odd *mask*. The mask approach rendered correctly on macOS 26 but not on
                // earlier versions, where the pill sub-paths failed to subtract from the band
                // and the highlight painted across the tab tops instead — lighting every
                // band-overlapping pill in the selection color. CGContext honors the even-odd
                // rule deterministically across OS versions, so the cutouts are reliable.
                Canvas { ctx, size in
                    guard hovered else { return }
                    var path = Path()
                    path.addRect(CGRect(origin: .zero, size: size))
                    for hole in holes { hole.addPath(to: &path) }
                    ctx.fill(
                        path,
                        with: .color(AppSettings.shared.globalTheme.color("colors.selectionBg")),
                        style: HolePunchedBand.fillStyle
                    )
                }
                .frame(height: 4)
                .allowsHitTesting(false)
            }
    }
}
