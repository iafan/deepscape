//
//  DraggableTabBar.swift
//  Deepscape
//
//  The interactive tab strip: the dumb, previewable `TabBar` plus the tab
//  drag-and-drop mechanics that can't live in it — the `TabDragArea` overlay drives an
//  `NSDraggingSession` and a shared `PaneHighlightOverlay` detach preview, pulling in the
//  window/AppKit stack that `TabBar` (a member of the DeepscapePreview target) must stay
//  clear of. This wrapper injects that overlay into a fully-configured `TabBar` rather than
//  re-declaring its presentation inputs, so the two never drift into parallel builders.
//

import AppKit
import SwiftUI

/// Wraps a dumb `TabBar` with tab drag-and-drop. The host builds and configures the `base`
/// strip (see `TabStripView` — the single source of the strip's presentation); this view
/// fills its `dragOverlay` slot with the `TabDragArea` layer, reading axis, selection color,
/// and the select handler straight off `base` so nothing is passed twice.
struct DraggableTabBar: View {
    /// The dumb strip, fully configured by the host. Every input but its `dragOverlay` slot
    /// passes straight through untouched.
    var base: TabBar
    /// Stable tab ids, parallel to `base.items` — the drag payload and drop-index vocabulary.
    var tabIDs: [UUID]
    /// Double-clicking the tab at the given index. The drag layer owns left-clicks on the
    /// pills, so the double-click is recognized there rather than by the dumb `TabBar`.
    var onDoubleClick: ((Int) -> Void)?
    /// Whether the dragged tab may be dropped onto this strip; a refused drop does nothing.
    var canDropTab: (UUID) -> Bool = { _ in true }
    /// A tab was dropped onto this strip at the given insertion index — perform the move.
    var onDropTab: ((UUID, Int) -> Void)?
    /// Files (from Finder, the desktop) were dropped onto this strip at the given insertion
    /// index — open them there as new tabs.
    var onDropFiles: (([URL], Int) -> Void)?
    /// A tab dragged from this strip was dropped in empty space — detach it into a new window
    /// at the given screen frame (the detach-preview frame the drag was showing).
    var onDetachTab: ((UUID, CGRect?) -> Void)?
    /// The source pane's frame in screen coordinates, evaluated lazily at drag start. Drives
    /// the detach-preview overlay's size and position.
    var paneScreenFrame: (() -> CGRect?)?
    /// Debug: tint the drag region yellow with the per-button cutouts showing through,
    /// mirroring the window band's blue tint. See the "Visualize draggable areas" setting.
    var visualizeDragAreas: Bool = false

    var body: some View {
        var bar = base
        // Only a real strip (tab ids + a drop handler) gets the drag layer; without it the
        // dumb bar renders exactly as-is.
        if let onDropTab, !tabIDs.isEmpty {
            bar.dragOverlay = { tabFrames, cutouts in
                AnyView(
                    TabDragArea(
                        tabFrames: tabFrames,
                        tabIDs: tabIDs,
                        cutouts: cutouts,
                        axis: base.axis,
                        indicatorColor: NSColor(base.selectionColor),
                        onSelect: base.onSelect,
                        onDoubleClick: onDoubleClick,
                        canDropTab: canDropTab,
                        onDropTab: onDropTab,
                        onDropFiles: onDropFiles,
                        onDetachTab: onDetachTab,
                        paneScreenFrame: paneScreenFrame
                    )
                    // Debug: tint the actual drag region — the tab pills minus the per-button
                    // cutouts — so the click-through holes are observable.
                    .overlay {
                        if visualizeDragAreas {
                            TabDragRegionShape(tabFrames: tabFrames, cutouts: cutouts)
                                .fill(Color.yellow.opacity(0.35), style: TabDragRegionShape.fillStyle)
                                .allowsHitTesting(false)
                        }
                    }
                )
            }
        }
        return bar
    }
}

/// Debug shape for the "Visualize draggable areas" setting: the tab-drag region — every tab
/// pill (a capsule) with the per-button cutouts wound in as holes — so an even-odd fill tints
/// exactly the area the drag overlay claims, the click-through holes reading as gaps. Mirrors
/// `HolePunchedBand` for the window band. Frames are in the "tabBar" space, which this overlay
/// shares, so the rects are used as absolute coordinates.
private struct TabDragRegionShape: Shape {
    var tabFrames: [Int: CGRect]
    var cutouts: [DragStripCutout]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for frame in tabFrames.values {
            let r = min(frame.width, frame.height) / 2   // a pill: corner radius = half height
            path.addRoundedRect(in: frame, cornerSize: CGSize(width: r, height: r))
        }
        for cutout in cutouts { cutout.addPath(to: &path) }
        return path
    }

    /// Even-odd, so the button cutouts punch holes in the pills regardless of winding.
    static let fillStyle = FillStyle(eoFill: true)
}

// MARK: - Drag & drop

/// The WindowController-free half of tab drag-and-drop. The model-level hand-off lives in
/// `TabDragSession` (`TabDragging.swift`).
enum TabDragPasteboard {
    /// Custom pasteboard type carrying the dragged tab's `id`. Private to this process.
    static let type = NSPasteboard.PasteboardType("com.deepscape.tab")
    /// The tab currently being dragged; drives the "dropped in empty space → detach" path.
    static var draggedTabID: UUID?
    /// True while the pointer is over a strip that would accept the drop (a real move,
    /// reorder, or self-drop no-op). The drag source reads it to hide the detach-preview
    /// overlay — dropping on a strip won't create a new window. Set by the destination's
    /// `draggingUpdated` / `draggingExited`; the source resets it at drag start/end.
    static var activeDropTarget = false
}

/// Transparent AppKit overlay covering the tab strip that turns a left-drag on a tab
/// into an `NSDraggingSession` (the source) and accepts drops of tabs and files (the
/// destination).
/// It also owns plain left-clicks (forwarding them to `onSelect`, or a double-click's second
/// click to `onDoubleClick`), since it sits above the SwiftUI tab buttons and consumes their
/// left mouse events. Right-clicks and scroll fall through to the layers below.
private struct TabDragArea: NSViewRepresentable {
    var tabFrames: [Int: CGRect]
    var tabIDs: [UUID]
    /// Per-button click-through cutouts (SwiftUI "tabBar" space): a left-click landing in one
    /// falls through to the SwiftUI button beneath (a close X or a status glyph) rather than
    /// selecting/dragging the tab. Each carries its own rounded-rect shape.
    var cutouts: [DragStripCutout]
    var axis: Axis
    /// Color of the drop insertion line — the theme's selection color, passed in (rather
    /// than read from AppSettings) so this file stays independent of app state.
    var indicatorColor: NSColor
    var onSelect: (Int) -> Void
    var onDoubleClick: ((Int) -> Void)?
    var canDropTab: (UUID) -> Bool
    var onDropTab: (UUID, Int) -> Void
    var onDropFiles: (([URL], Int) -> Void)?
    var onDetachTab: ((UUID, CGRect?) -> Void)?
    var paneScreenFrame: (() -> CGRect?)?

    func makeNSView(context: Context) -> TabDragAreaView {
        let view = TabDragAreaView()
        view.registerForDraggedTypes([TabDragPasteboard.type, .fileURL])
        view.apply(self)
        return view
    }

    func updateNSView(_ nsView: TabDragAreaView, context: Context) {
        nsView.apply(self)
    }
}

private final class TabDragAreaView: NSView, NSDraggingSource {
    private var tabFrames: [Int: CGRect] = [:]
    private var tabIDs: [UUID] = []
    private var cutouts: [DragStripCutout] = []
    private var axis: Axis = .horizontal
    private var onSelect: ((Int) -> Void)?
    private var onDoubleClick: ((Int) -> Void)?
    private var canDropTab: ((UUID) -> Bool)?
    private var onDropTab: ((UUID, Int) -> Void)?
    private var onDropFiles: (([URL], Int) -> Void)?
    private var onDetachTab: ((UUID, CGRect?) -> Void)?
    private var paneScreenFrame: (() -> CGRect?)?
    private var indicatorColor: NSColor = .controlAccentColor

    private let indicator = CALayer()

    /// The detach-preview overlay shown during a drag that would create a new window, plus
    /// the geometry that keeps it under the cursor (the grab offset from the source pane's
    /// origin to the mouse at drag start). Live only for the duration of a drag. It reuses
    /// the shared `PaneHighlightOverlay`, so a detach preview and a resize target draw as the
    /// same filled window silhouette (see `LeaderKeyManager+WindowResize`).
    private var detachOverlay: PaneHighlightOverlay?
    /// The source pane's size — the preview's constant size while it tracks the cursor.
    private var detachSize: CGSize = .zero
    /// Whether the preview is currently on screen (shown off a strip, hidden over one), so a
    /// move can pick the cheap reposition over a content-rebuilding `show`.
    private var detachVisible = false
    /// Where a detach drop will place the new window — the preview's current screen frame,
    /// tracked here since the overlay owns its panel privately. `nil` when no detach is on
    /// offer (the source window's only tab has nowhere to detach to).
    private var detachPreviewFrame: CGRect?
    private var grabOffset: CGPoint = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        indicator.isHidden = true
        indicator.cornerRadius = 1
        layer?.addSublayer(indicator)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    fileprivate func apply(_ config: TabDragArea) {
        tabFrames = config.tabFrames
        tabIDs = config.tabIDs
        cutouts = config.cutouts
        axis = config.axis
        indicatorColor = config.indicatorColor
        onSelect = config.onSelect
        onDoubleClick = config.onDoubleClick
        canDropTab = config.canDropTab
        onDropTab = config.onDropTab
        onDropFiles = config.onDropFiles
        onDetachTab = config.onDetachTab
        paneScreenFrame = config.paneScreenFrame
    }

    // Claim a left-click/drag only when it starts *on a tab*, leaving the strip's empty
    // background to the layers below; accept drops anywhere on the strip. Right-clicks and
    // scroll also fall through (to RightClickArea, the ScrollView).
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let type = NSApp.currentEvent?.type else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        switch type {
        case .leftMouseDown:
            let sp = CGPoint(x: local.x, y: bounds.height - local.y)
            // A click on a per-button cutout (a visible close X or a status glyph) falls through
            // to the SwiftUI button beneath, which owns its own feedback and fires its action —
            // the same rounded-rect hole-test the window-drag band uses for its cutouts.
            if cutouts.contains(where: { roundedRectContains($0.rect, $0.cornerRadius, sp) }) { return nil }
            return tabFrames.values.contains { $0.contains(sp) } ? self : nil
        case .leftMouseDragged, .leftMouseUp:
            // Drop-target hit-testing during an active drag session — accept the whole strip.
            return self
        default:
            return nil
        }
    }

    // MARK: Geometry (tab frames are SwiftUI y-down; this view is AppKit y-up)

    private func swiftUIPoint(fromWindow location: NSPoint) -> CGPoint {
        let p = convert(location, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }

    private func tabIndex(atWindow location: NSPoint) -> Int? {
        let sp = swiftUIPoint(fromWindow: location)
        return tabFrames.first { $0.value.contains(sp) }?.key
    }

    /// Insertion index for a drop at `location`: the first tab whose midpoint the pointer
    /// is before, else past the end.
    private func insertionIndex(atWindow location: NSPoint) -> Int {
        let sp = swiftUIPoint(fromWindow: location)
        for (i, frame) in tabFrames.sorted(by: { $0.key < $1.key }) {
            let mid = axis == .vertical ? frame.midY : frame.midX
            let coord = axis == .vertical ? sp.y : sp.x
            if coord < mid { return i }
        }
        return tabIDs.count
    }

    // MARK: Left click vs. drag

    override func mouseDown(with event: NSEvent) {
        guard let index = tabIndex(atWindow: event.locationInWindow) else { return }
        let start = event.locationInWindow
        let threshold: CGFloat = 4
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                // Released without moving → a click. The first click of a double-click has
                // already selected the tab, so the second one only runs the double-click.
                if event.clickCount == 2, let onDoubleClick {
                    onDoubleClick(index)
                } else {
                    onSelect?(index)
                }
                return
            }
            let p = next.locationInWindow
            if abs(p.x - start.x) > threshold || abs(p.y - start.y) > threshold {
                beginDrag(tabIndex: index, event: next)
                return
            }
        }
    }

    private func beginDrag(tabIndex index: Int, event: NSEvent) {
        guard tabIDs.indices.contains(index), let frame = tabFrames[index] else { return }
        let tabID = tabIDs[index]
        let item = NSPasteboardItem()
        item.setString(tabID.uuidString, forType: TabDragPasteboard.type)
        let dragItem = NSDraggingItem(pasteboardWriter: item)
        // Convert the tab's SwiftUI (y-down) frame to this view's AppKit (y-up) coords.
        let dragFrame = CGRect(x: frame.minX, y: bounds.height - frame.maxY,
                               width: frame.width, height: frame.height)
        dragItem.setDraggingFrame(dragFrame, contents: dragImage(ofTabRect: dragFrame))
        TabDragPasteboard.draggedTabID = tabID
        // We begin the drag on a tab, i.e. over the source strip (a drop target), so the
        // detach preview starts hidden and only appears once the drag leaves every strip.
        TabDragPasteboard.activeDropTarget = true
        setUpDetachPreview(mouseDownEvent: event)
        let session = beginDraggingSession(with: [dragItem], event: event, source: self)
        // A drop in empty space ends the session "unaccepted" (operation == []) and we detach
        // there. Suppress AppKit's slide-back-to-origin animation for that case, so the tab
        // doesn't fly back before the detached window appears — the window opens instantly.
        session.animatesToStartingPositionsOnCancelOrFail = false
    }

    /// Build the detach-preview overlay (sized to the source pane) and record the grab
    /// offset from the pane's origin to the mouse, so the preview tracks the cursor with the
    /// tab held at the same spot the drag started. Kept hidden until the drag leaves a strip.
    private func setUpDetachPreview(mouseDownEvent event: NSEvent) {
        // A `nil` frame means a drop wouldn't detach (the window's only tab has nowhere to go)
        // → no preview, so the drag shows no new-window affordance.
        guard let paneScreenFrame, let window, let paneFrame = paneScreenFrame(),
              paneFrame.width > 1, paneFrame.height > 1 else { return }
        let mouseScreen = window.convertPoint(toScreen: event.locationInWindow)
        grabOffset = CGPoint(x: mouseScreen.x - paneFrame.minX, y: mouseScreen.y - paneFrame.minY)
        // Its own overlay instance at the floating level (like the source window's chrome);
        // created hidden and revealed by the first movedTo off a strip, since a drop over a
        // strip reorders rather than detaches.
        detachOverlay = PaneHighlightOverlay(level: .floating)
        detachSize = paneFrame.size
        detachPreviewFrame = CGRect(origin: paneFrame.origin, size: paneFrame.size)
        detachVisible = false
    }

    /// A snapshot of the strip's rendered content under the tab (its pill + label), clipped
    /// to a capsule so the drag image reads as just the pill — the rectangular strip
    /// background around it is masked away to transparency.
    private func dragImage(ofTabRect rect: CGRect) -> NSImage? {
        guard let content = window?.contentView else { return nil }
        let rectInContent = content.convert(rect, from: self)
        guard let rep = content.bitmapImageRepForCachingDisplay(in: rectInContent) else { return nil }
        content.cacheDisplay(in: rectInContent, to: rep)

        let image = NSImage(size: rect.size)
        image.lockFocus()
        let bounds = CGRect(origin: .zero, size: rect.size)
        let radius = min(bounds.width, bounds.height) / 2   // a pill: corner radius = half height
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()
        rep.draw(in: bounds)
        image.unlockFocus()
        return image
    }

    // MARK: Drag source

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .move
    }

    /// Follow the cursor with the detach preview and toggle it against `activeDropTarget`:
    /// hidden while over a strip that would accept the drop, shown otherwise (where a drop
    /// would detach). It ignores mouse events, so it never blocks the drag from reaching a
    /// strip beneath it — which is what keeps `activeDropTarget` accurate.
    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        guard let overlay = detachOverlay else { return }
        let mouse = NSEvent.mouseLocation
        let frame = CGRect(x: mouse.x - grabOffset.x, y: mouse.y - grabOffset.y,
                           width: detachSize.width, height: detachSize.height)
        detachPreviewFrame = frame
        if TabDragPasteboard.activeDropTarget {
            if detachVisible { overlay.hide(); detachVisible = false }
        } else if !detachVisible {
            // paneFrame == windowFrame → the border rounds all four corners; filled → the
            // translucent accent interior of the window this drop would create.
            overlay.show(screenFrame: frame, windowFrame: frame, filled: true)
            detachVisible = true
        } else {
            overlay.move(to: frame)   // cheap reposition while it tracks the cursor
        }
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let tabID = TabDragPasteboard.draggedTabID
        let frame = detachPreviewFrame
        TabDragPasteboard.draggedTabID = nil
        TabDragPasteboard.activeDropTarget = false
        detachOverlay?.hide()
        detachOverlay = nil
        detachVisible = false
        // No destination accepted the drop (empty space, this window's content, the desktop)
        // → detach the tab into its own new window at the preview frame (a nil frame lets
        // the detach fall back to the default placement).
        if operation == [], let tabID {
            onDetachTab?(tabID, frame)
        }
    }

    // MARK: Drop destination

    /// What dropping at the current pointer location would do on this strip.
    private enum DropDecision {
        /// A real reorder / cross-strip move landing at `index` — show the line, perform it.
        case move(index: Int)
        /// Recognized as our tab but the drop wouldn't change anything (dropping it right
        /// before or after itself in its own strip) or isn't allowed (`canDropTab`) — cancel it
        /// quietly: no line, no reorder, and crucially no detach.
        case suppress
        /// Files from outside — open them as new tabs at `index`, where the line shows.
        case openFiles(index: Int)
        /// Nothing this strip handles (no tab payload, no openable files).
        case none
    }

    private func dropDecision(for sender: NSDraggingInfo) -> DropDecision {
        let index = insertionIndex(atWindow: sender.draggingLocation)
        guard let dragged = TabDragPasteboard.draggedTabID else {
            let hasFiles = onDropFiles != nil
                && !sender.draggingPasteboard.droppedFileURLs(foldersIncluded: false).isEmpty
            return hasFiles ? .openFiles(index: index) : .none
        }
        // Same strip and the slot is the tab's own or the one just past it → no change.
        if let d = tabIDs.firstIndex(of: dragged), index == d || index == d + 1 {
            return .suppress
        }
        return canDropTab?(dragged) == false ? .suppress : .move(index: index)
    }

    /// Map a decision to the operation reported to AppKit. `.suppress` reports `.move` even
    /// though nothing happens: the source detaches only when the session ends *unaccepted*
    /// (`operation == []`), so a suppressed no-op must still read as accepted — otherwise
    /// dropping a tab back on itself would detach it into a new window.
    private func operation(for decision: DropDecision) -> NSDragOperation {
        switch decision {
        case .move, .suppress: return .move
        case .openFiles: return .copy
        case .none: return []
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let decision = dropDecision(for: sender)
        switch decision {
        case .move(let index), .openFiles(let index): showIndicator(at: index)
        case .suppress, .none: indicator.isHidden = true
        }
        // This strip accepts a tab drop (a move, reorder, or self-drop no-op) → tell the source
        // to hide its detach preview. A file drop has no such source; `.none` isn't ours.
        switch decision {
        case .move, .suppress: TabDragPasteboard.activeDropTarget = true
        case .openFiles, .none: break
        }
        return operation(for: decision)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        indicator.isHidden = true
        // Left this strip → a drop here is no longer on offer; the source may show the
        // detach preview again until the pointer enters another strip.
        TabDragPasteboard.activeDropTarget = false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        indicator.isHidden = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        indicator.isHidden = true
        switch dropDecision(for: sender) {
        case .move(let index):
            guard let string = sender.draggingPasteboard.string(forType: TabDragPasteboard.type),
                  let tabID = UUID(uuidString: string) else { return false }
            onDropTab?(tabID, index)
            return true
        case .suppress:
            return true   // accepted, but intentionally does nothing (and so won't detach)
        case .openFiles(let index):
            let files = sender.draggingPasteboard.droppedFileURLs(foldersIncluded: false)
            onDropFiles?(files, index)
            return true
        case .none:
            return false
        }
    }

    /// Draw the insertion line at the boundary before `index`.
    private func showIndicator(at index: Int) {
        guard !tabFrames.isEmpty else { indicator.isHidden = true; return }
        let ordered = tabFrames.sorted { $0.key < $1.key }
        let thickness: CGFloat = 2
        // A representative frame to size the line's cross-axis span.
        let ref = tabFrames[min(index, tabIDs.count - 1)] ?? ordered.first!.value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if axis == .vertical {
            let y: CGFloat = index <= 0 ? ordered.first!.value.minY
                : index >= tabIDs.count ? ordered.last!.value.maxY
                : (tabFrames[index]?.minY ?? ordered.last!.value.maxY)
            indicator.frame = CGRect(x: ref.minX, y: bounds.height - y - thickness / 2,
                                     width: ref.width, height: thickness)
        } else {
            let x: CGFloat = index <= 0 ? ordered.first!.value.minX
                : index >= tabIDs.count ? ordered.last!.value.maxX
                : (tabFrames[index]?.minX ?? ordered.last!.value.maxX)
            indicator.frame = CGRect(x: x - thickness / 2, y: bounds.height - ref.maxY,
                                     width: thickness, height: ref.height)
        }
        indicator.backgroundColor = indicatorColor.cgColor
        indicator.isHidden = false
        CATransaction.commit()
    }
}
