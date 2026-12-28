//
//  PaneHighlightOverlay.swift
//  Deepscape
//
//  The single source of truth for pane-border highlights — the accent outline drawn
//  around a pane by keyboard navigation (LeaderKeyManager) and by the context-menu
//  hover highlight (WindowController+MenuHoverHighlight). Both drive the same
//  `PaneHighlightOverlay`, so the geometry, the border view, and the panel lifecycle
//  live in one place with no drift between the two call sites.
//

import AppKit
import Combine
import SwiftUI

enum PaneHighlightGeometry {
    /// The window's outer corner radius (matches the chrome's rounding).
    static let windowCornerRadius: CGFloat = 16

    /// Per-corner radii for a border tracing `paneFrame` inside `windowFrame` (both in
    /// screen coords, y-up). A corner that coincides with a window corner takes the
    /// window's radius so the border hugs the rounded window; an interior corner (one
    /// meeting a divider) takes the pane radius when rounded panes are enabled, else
    /// stays square. When the pane fills the window, all four corners round to the
    /// window radius — i.e. a whole-window highlight.
    static func cornerRadii(paneFrame: CGRect, windowFrame: CGRect) -> RectangleCornerRadii {
        let tol: CGFloat = 2
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= tol }
        let atLeft = near(paneFrame.minX, windowFrame.minX)
        let atRight = near(paneFrame.maxX, windowFrame.maxX)
        let atTop = near(paneFrame.maxY, windowFrame.maxY)      // screen y-up: top = maxY
        let atBottom = near(paneFrame.minY, windowFrame.minY)

        let interior: CGFloat = AppSettings.shared.roundedPaneCorners.boolValue ? PaneView.paneCornerRadius : 0
        func radius(_ vertical: Bool, _ horizontal: Bool) -> CGFloat {
            (vertical && horizontal) ? windowCornerRadius : interior
        }
        return RectangleCornerRadii(
            topLeading: radius(atTop, atLeft),
            bottomLeading: radius(atBottom, atLeft),
            bottomTrailing: radius(atBottom, atRight),
            topTrailing: radius(atTop, atRight)
        )
    }
}

/// The highlight border itself: an `outlineColor` halo under an `accentColor` stroke,
/// with independent per-corner radii so it can match the window's rounded corners where
/// they coincide and stay square (or pane-rounded) at interior corners. A dumb,
/// previewable view — both colors are passed in, nothing is read from settings here.
struct PaneBorderView: View {
    let radii: RectangleCornerRadii
    let outlineColor: Color
    let accentColor: Color
    var borderWidth: CGFloat = 3
    /// An optional translucent fill inside the border, painted before the strokes so the
    /// frame reads as the silhouette of a whole window (as the tab-detach preview does),
    /// not just an outline. `nil` leaves the interior see-through (navigation, hover).
    var fillColor: Color? = nil

    var body: some View {
        ZStack {
            if let fillColor {
                UnevenRoundedRectangle(cornerRadii: radii).fill(fillColor)
            }
            UnevenRoundedRectangle(cornerRadii: radii)
                .strokeBorder(outlineColor, lineWidth: borderWidth * 2)
            UnevenRoundedRectangle(cornerRadii: radii)
                .strokeBorder(accentColor, lineWidth: borderWidth)
        }
    }
}

/// An optional decoration drawn inside a pane highlight, on top of the border. Each
/// case is a distinct highlight "mode" — the two split directions a menu item previews,
/// or a centered label (the display number the window-resize gesture shows on every other
/// display) — and the set is open: a new mode annotates a highlight without touching the
/// call sites, which only pass a mode along.
enum PaneHighlightMode {
    case splitHorizontal   // horizontal split → a vertical divider down the middle
    case splitVertical     // vertical split → a horizontal divider across the middle
    /// Panes along a split's axis, sized by `ratios`, with a bar at each divider and
    /// the pane at `added`, if any, tinted.
    case panes(PaneOrientation, ratios: [Double], added: Int? = nil)
    /// Two panes about to swap places: `panes` for the pair, with arrows across the line
    /// where they meet.
    case swap(PaneOrientation, ratios: [Double])
    case label(String)     // a short text centered in the frame

    /// The split modes by name, as a menu item's `highlightMode` names them. The modes that
    /// carry values have no name.
    init?(rawValue: String) {
        switch rawValue {
        case "splitHorizontal": self = .splitHorizontal
        case "splitVertical": self = .splitVertical
        default: return nil
        }
    }

    /// The decoration this mode draws over the highlighted pane, in the same colors as
    /// the border it sits inside. `radii` are that border's.
    @ViewBuilder func overlay(radii: RectangleCornerRadii, outlineColor: Color, accentColor: Color) -> some View {
        switch self {
        case .splitHorizontal:
            DividerBar(orientation: .vertical, outlineColor: outlineColor, accentColor: accentColor)
        case .splitVertical:
            DividerBar(orientation: .horizontal, outlineColor: outlineColor, accentColor: accentColor)
        case .panes(let orientation, let ratios, let added):
            PaneSlotsView(orientation: orientation, ratios: ratios, added: added, frameRadii: radii,
                          outlineColor: outlineColor, accentColor: accentColor)
        case .swap(let orientation, let ratios):
            SwapView(orientation: orientation, ratios: ratios,
                     outlineColor: outlineColor, accentColor: accentColor)
        case .label(let text):
            Text(text)
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .foregroundStyle(accentColor)
                .shadow(color: outlineColor, radius: 1)
        }
    }
}

/// A center divider bar in the same style as `PaneBorderView` — an `accentColor` fill
/// under an `outlineColor` outline — spanning the pane edge to edge along its long axis.
/// A dumb rendering primitive for the split modes; both colors are passed in.
private struct DividerBar: View {
    enum Orientation { case vertical, horizontal }
    let orientation: Orientation
    let outlineColor: Color
    let accentColor: Color
    var accentWidth: CGFloat = 3
    var outlineWidth: CGFloat = 1.5
    /// Clear space between each end of the bar's outline and the frame border, sized to
    /// the frame border's outline band so the two outlines read as separate.
    var endGap: CGFloat = 6

    var body: some View {
        let isVertical = orientation == .vertical
        // Square-capped: the outline layer runs to `endGap` from the frame; the accent
        // is inset a further `outlineWidth` so the outline wraps the ends too, matching
        // it along the sides.
        ZStack {
            bar(thickness: accentWidth + outlineWidth * 2, color: outlineColor,
                isVertical: isVertical, endInset: endGap)
            bar(thickness: accentWidth, color: accentColor,
                isVertical: isVertical, endInset: endGap + outlineWidth)
        }
    }

    private func bar(thickness: CGFloat, color: Color, isVertical: Bool, endInset: CGFloat) -> some View {
        Rectangle()
            .fill(color)
            .frame(width: isVertical ? thickness : nil,
                   height: isVertical ? nil : thickness)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(isVertical ? .vertical : .horizontal, endInset)
    }
}

/// Draws where a split's dividers fall for the given ratios, laid out as `RatioSplitView`
/// lays out the panes themselves, and tints one pane.
private struct PaneSlotsView: View {
    let orientation: PaneOrientation
    let ratios: [Double]
    var added: Int? = nil
    /// The corners of the frame around the area, which the tint follows.
    var frameRadii = RectangleCornerRadii()
    let outlineColor: Color
    let accentColor: Color

    /// Wide enough for the bar with its outline.
    private let barSpan: CGFloat = 6
    /// How far the tint stays from the edge of the area and from the middle of a divider. Both
    /// leave the clearance a bar's ends have from the frame (see `DividerBar.endGap`).
    private let tintFrameInset: CGFloat = 7.5
    private let tintBarInset: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let horizontal = orientation == .horizontal
            let length = horizontal ? geo.size.width : geo.size.height
            let gap = PaneDivider.splitThickness
            let available = max(length - gap * CGFloat(max(ratios.count - 1, 0)), 0)
            // Where the pane at `index` starts along the axis.
            let start: (Int) -> CGFloat = { index in
                CGFloat(ratios[..<index].reduce(0, +)) * available + gap * CGFloat(index)
            }

            ZStack(alignment: .topLeading) {
                if let added, ratios.indices.contains(added) {
                    let from = added == 0 ? tintFrameInset : start(added) - gap / 2 + tintBarInset
                    let to = added == ratios.count - 1
                        ? length - tintFrameInset : start(added + 1) - gap / 2 - tintBarInset
                    let size = max(to - from, 0)
                    let breadth = max((horizontal ? geo.size.height : geo.size.width) - tintFrameInset * 2, 0)
                    UnevenRoundedRectangle(cornerRadii: tintRadii(added))
                        .fill(accentColor.opacity(0.2))
                        .frame(width: horizontal ? size : breadth, height: horizontal ? breadth : size)
                        .offset(x: horizontal ? from : tintFrameInset, y: horizontal ? tintFrameInset : from)
                }
                ForEach(Array(ratios.indices.dropFirst()), id: \.self) { index in
                    let origin = start(index) - gap / 2 - barSpan / 2
                    DividerBar(orientation: horizontal ? .vertical : .horizontal,
                               outlineColor: outlineColor, accentColor: accentColor)
                        .frame(width: horizontal ? barSpan : geo.size.width,
                               height: horizontal ? geo.size.height : barSpan)
                        .offset(x: horizontal ? origin : 0, y: horizontal ? 0 : origin)
                }
            }
        }
    }

    /// Concentric with the frame at the corners the pane shares with it, square elsewhere.
    private func tintRadii(_ added: Int) -> RectangleCornerRadii {
        let horizontal = orientation == .horizontal
        let isFirst = added == 0
        let isLast = added == ratios.count - 1
        func radius(_ frameRadius: CGFloat, _ sharesCorner: Bool) -> CGFloat {
            sharesCorner ? max(frameRadius - tintFrameInset, 0) : 0
        }
        return RectangleCornerRadii(
            topLeading: radius(frameRadii.topLeading, isFirst),
            bottomLeading: radius(frameRadii.bottomLeading, horizontal ? isFirst : isLast),
            bottomTrailing: radius(frameRadii.bottomTrailing, isLast),
            topTrailing: radius(frameRadii.topTrailing, horizontal ? isLast : isFirst)
        )
    }
}

/// The line where two panes meet, broken by a pair of arrows pointing the ways they'll move.
private struct SwapView: View {
    let orientation: PaneOrientation
    let ratios: [Double]
    let outlineColor: Color
    let accentColor: Color
    /// The same widths as `PaneBorderView` and `DividerBar`, so the arrows match the frame.
    var accentWidth: CGFloat = 3
    var outlineWidth: CGFloat = 1.5

    var body: some View {
        GeometryReader { geo in
            let horizontal = orientation == .horizontal
            let length = horizontal ? geo.size.width : geo.size.height
            let size = min(56, min(geo.size.width, geo.size.height) * 0.5)
            // Kept clear of the frame when one pane is a sliver.
            let inset = size / 2 + 12
            let center = min(max(length * CGFloat(ratios.first ?? 0.5), inset), max(length - inset, inset))
            let position = CGPoint(x: horizontal ? center : geo.size.width / 2,
                                   y: horizontal ? geo.size.height / 2 : center)

            PaneSlotsView(orientation: orientation, ratios: ratios,
                          outlineColor: outlineColor, accentColor: accentColor)
                .overlay {
                    // An opaque fill: the default foreground is translucent and leaves a trace.
                    Rectangle()
                        .fill(.black)
                        .frame(width: size + 4, height: size + 4)
                        .position(position)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
            ZStack {
                arrows(width: accentWidth + outlineWidth * 2, color: outlineColor)
                arrows(width: accentWidth, color: accentColor)
            }
            .frame(width: size, height: size * 0.7)
            .rotationEffect(horizontal ? .zero : .degrees(90))
            .position(position)
        }
    }

    private func arrows(width: CGFloat, color: Color) -> some View {
        SwapArrows().stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}

/// Two arrows, one above the other: the upper pointing left, the lower pointing right.
private struct SwapArrows: Shape {
    func path(in rect: CGRect) -> Path {
        let head = rect.height * 0.25
        var path = Path()
        func arrow(y: CGFloat, from tail: CGFloat, to tip: CGFloat) {
            let back = tip > tail ? tip - head : tip + head
            path.move(to: CGPoint(x: tail, y: y))
            path.addLine(to: CGPoint(x: tip, y: y))
            path.move(to: CGPoint(x: back, y: y - head))
            path.addLine(to: CGPoint(x: tip, y: y))
            path.addLine(to: CGPoint(x: back, y: y + head))
        }
        arrow(y: rect.minY + head, from: rect.maxX, to: rect.minX)
        arrow(y: rect.maxY - head, from: rect.minX, to: rect.maxX)
        return path
    }
}

/// A reusable floating overlay that draws a pane highlight — the accent border, plus
/// an optional `PaneHighlightMode` decoration — around a pane or a sub-region of it.
/// Owns a single borderless panel; callers just ask it to `show`/`hide`. Both keyboard
/// navigation and the context-menu split preview hold their own instance (with their
/// own panel level and fade behavior) instead of each managing panels and geometry.
final class PaneHighlightOverlay {
    /// Which of a group's window-relative rects to trace.
    enum Region { case pane, content }

    private let level: NSWindow.Level
    private let fadeOutDuration: TimeInterval
    private var panel: NSPanel?
    /// Bumped on every show/hide so a fade-out's completion can't order out a panel a
    /// later show has already revealed (the classic rapid-toggle inversion).
    private var generation = 0

    /// Live tracking of a target: when a highlight is shown with `track: true`, the overlay
    /// re-derives its frame via `resolveFrames` whenever a trigger fires and redraws — so a
    /// highlight follows a window/pane resize or move on its own, with no caller wiring
    /// observers. Static (non-tracking) shows leave these nil. The triggers are window
    /// notifications (`trackObservers`) and, for a pane, its frame-change signal
    /// (`frameCancellable`): a pane's on-screen rect settles a layout pass *after* the window's
    /// didResize, so a pane highlight must reflow on that signal, not the resize.
    private var trackObservers: [NSObjectProtocol] = []
    private var frameCancellable: AnyCancellable?
    private var resolveFrames: (() -> (screen: CGRect, window: CGRect)?)?
    private var trackedMode: PaneHighlightMode?
    private var trackedFilled = false

    /// - Parameters:
    ///   - level: window level for the panel (e.g. above the window, below the menu).
    ///   - fadeOutDuration: 0 hides instantly (right for hover, which flips fast); a
    ///     small value fades out (right for navigation).
    init(level: NSWindow.Level, fadeOutDuration: TimeInterval = 0) {
        self.level = level
        self.fadeOutDuration = fadeOutDuration
    }

    /// Highlight `group`'s `region` (optionally with a mode decoration) in `window`. With
    /// `track`, the border follows `window` as it resizes/moves, re-reading the pane's live
    /// `frameInWindow` — so a resize elsewhere repositions the highlight without that code
    /// knowing the highlight exists.
    func show(group: TabGroup, region: Region = .pane,
              mode: PaneHighlightMode? = nil, filled: Bool = false, in window: NSWindow,
              track: Bool = false) {
        let resolve: () -> (screen: CGRect, window: CGRect)? = { [weak window, weak group] in
            guard let window, let group else { return nil }
            let frameInWindow = region == .content ? group.contentFrameInWindow : group.frameInWindow
            guard frameInWindow != .zero else { return nil }
            return (window.convertToScreen(frameInWindow), window.frame)
        }
        // A pane follows its own re-measure for size (the window's didResize is too early — the
        // pane relayout lands a pass later) and the window's move for position.
        present(resolve, mode: mode, filled: filled, track: track ? window : nil,
                notifications: [NSWindow.didMoveNotification],
                frameSignal: track ? group.frameInWindowChanged.map { _ in }.eraseToAnyPublisher() : nil)
    }

    /// Highlight the whole of `window` (all four corners rounded to the window radius). With
    /// `track`, the border follows the window as it resizes/moves.
    func show(wholeWindow window: NSWindow, mode: PaneHighlightMode? = nil,
              filled: Bool = false, track: Bool = false) {
        let resolve: () -> (screen: CGRect, window: CGRect)? = { [weak window] in
            guard let window else { return nil }
            return (window.frame, window.frame)
        }
        // A whole-window highlight tracks the window's own frame, updated synchronously by
        // `setFrame`, so its resize and move are the right triggers.
        present(resolve, mode: mode, filled: filled, track: track ? window : nil,
                notifications: [NSWindow.didResizeNotification, NSWindow.didMoveNotification],
                frameSignal: nil)
    }

    /// Highlight an explicit screen-space rect within `windowFrame`. Lets a caller that
    /// already resolved the frame (e.g. a resize preview) reuse the overlay. Always static —
    /// no target to follow — so it clears any prior tracking.
    /// `filled` paints the translucent accent interior used to preview a whole window
    /// (the resize target frame); left off, the interior stays see-through.
    func show(screenFrame: CGRect, windowFrame: CGRect,
              mode: PaneHighlightMode? = nil, filled: Bool = false) {
        stopTracking()
        redraw(screenFrame: screenFrame, windowFrame: windowFrame, mode: mode, filled: filled)
    }

    /// Draw now from `resolve`, and — when `window` is non-nil — keep following it. A nil
    /// resolve result (pane not yet measured, window gone) hides rather than drawing a stale
    /// frame.
    private func present(_ resolve: @escaping () -> (screen: CGRect, window: CGRect)?,
                         mode: PaneHighlightMode?, filled: Bool, track window: NSWindow?,
                         notifications: [NSNotification.Name],
                         frameSignal: AnyPublisher<Void, Never>?) {
        stopTracking()
        if let window {
            resolveFrames = resolve
            trackedMode = mode
            trackedFilled = filled
            for name in notifications {
                trackObservers.append(NotificationCenter.default.addObserver(
                    forName: name, object: window, queue: .main) { [weak self] _ in self?.reflow() })
            }
            frameCancellable = frameSignal?.receive(on: RunLoop.main).sink { [weak self] in self?.reflow() }
        }
        guard let frames = resolve() else { orderOutPanel(); return }
        redraw(screenFrame: frames.screen, windowFrame: frames.window, mode: mode, filled: filled)
    }

    /// Re-derive and redraw a tracked highlight after one of its triggers fired. A nil resolve
    /// (window gone, pane not measured) leaves the last frame untouched rather than clearing.
    private func reflow() {
        guard let resolveFrames, let frames = resolveFrames() else { return }
        redraw(screenFrame: frames.screen, windowFrame: frames.window,
               mode: trackedMode, filled: trackedFilled)
    }

    private func stopTracking() {
        for observer in trackObservers { NotificationCenter.default.removeObserver(observer) }
        trackObservers.removeAll()
        frameCancellable = nil
        resolveFrames = nil
        trackedMode = nil
        trackedFilled = false
    }

    private func redraw(screenFrame: CGRect, windowFrame: CGRect,
                        mode: PaneHighlightMode? = nil, filled: Bool = false) {
        let radii = PaneHighlightGeometry.cornerRadii(paneFrame: screenFrame, windowFrame: windowFrame)
        // Resolve the colors once, here, and pass them into the dumb views below. The
        // halo is a soft translucent-black band under the accent stroke.
        let outlineColor = Color.black.opacity(0.15)
        let accentColor = AppSettings.shared.globalTheme.color("colors.selectionBg")
        // Matches `TabDetachPreviewView`'s translucent accent fill, so a resize target and
        // a detach preview read as the same "window about to appear" silhouette.
        let fillColor = filled ? accentColor.opacity(0.12) : nil
        let content = ZStack {
            PaneBorderView(radii: radii, outlineColor: outlineColor,
                           accentColor: accentColor, fillColor: fillColor)
            if let mode { mode.overlay(radii: radii, outlineColor: outlineColor, accentColor: accentColor) }
        }
        generation += 1
        let panel = ensurePanel()
        panel.contentView = NSHostingView(rootView: content)
        panel.setFrame(screenFrame, display: true)
        // Cancel any in-flight fade-out so it can't keep animating this shown panel.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.orderFront(nil)
    }

    /// Reposition an already-shown highlight without rebuilding its content — the cheap
    /// per-frame path for a highlight dragged under the cursor (the tab-detach preview),
    /// where calling `show` on every mouse-moved event would rebuild the hosting view. The
    /// border, fill, and corner radii stay those of the last `show`; callers that keep the
    /// frame congruent — same size, `paneFrame == windowFrame` — keep constant radii, so
    /// only the panel's position changes. A no-op before the first `show`.
    func move(to screenFrame: CGRect) {
        panel?.setFrame(screenFrame, display: true)
    }

    func hide() {
        stopTracking()
        orderOutPanel()
    }

    /// Fade/order the panel out without touching tracking — so a tracked highlight whose pane
    /// isn't measured yet can go dark and still follow the window once it is.
    private func orderOutPanel() {
        guard let panel, panel.alphaValue > 0 else { return }
        generation += 1
        guard fadeOutDuration > 0 else { panel.orderOut(nil); return }
        let token = generation
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = fadeOutDuration
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak panel] in
            guard let self, self.generation == token else { return }
            panel?.orderOut(nil)
        })
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(contentRect: .zero,
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = level
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .transient]
        p.hasShadow = false
        panel = p
        return p
    }
}
