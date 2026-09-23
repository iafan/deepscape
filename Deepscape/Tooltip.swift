import SwiftUI
import AppKit

// MARK: - Placement

/// Which side of the target the tooltip bubble is placed on. When the chosen side has no room
/// on screen, the panel flips to the opposite side (see `TooltipPanel.show`). A horizontal tab
/// strip wants `.bottom`/`.top`; a vertical sidebar wants `.right` (left strip) or `.left`
/// (right strip) so the bubble reaches away from the tabs into the content.
enum TooltipPlacement {
    case top, bottom, left, right

    var opposite: TooltipPlacement {
        switch self {
        case .top: return .bottom
        case .bottom: return .top
        case .left: return .right
        case .right: return .left
        }
    }

    /// True for placements that live above/below the target (positioned on the y-axis), so the
    /// screen-fit check and the flip look at the y-axis; false for left/right (x-axis).
    var isVertical: Bool { self == .top || self == .bottom }
}

// MARK: - Style

/// Look-and-timing knobs for a tooltip. The defaults give a compact dark bubble that
/// appears after a short delay — much snappier than SwiftUI's `.help()`, whose system
/// delay is long and fixed.
struct TooltipStyle {
    /// Which side of the target the bubble prefers (flipping to the opposite side when the
    /// preferred one has no room).
    var placement: TooltipPlacement = .bottom
    /// Hover time before the tooltip appears.
    var delay: Double = 0.35
    var background: Color = Color(white: 0.14)
    var foreground: Color = .white.opacity(0.92)
    var border: Color = .white.opacity(0.10)
    var font: Font = .system(size: 12)
    var cornerRadius: CGFloat = 6
    var horizontalPadding: CGFloat = 12
    var verticalPadding: CGFloat = 8
    /// The bubble wraps rather than growing past this width.
    var maxWidth: CGFloat = 320
    var lineLimit: Int = 3
    /// Gap between the target's edge and the bubble.
    var gap: CGFloat = 6
}

// MARK: - Bubble (the previewable SwiftUI component)

/// The tooltip's visual — a rounded bubble of text. Pure SwiftUI so it renders in the
/// DeepscapePreview canvas; the app shows it by hosting this same view in a floating
/// `TooltipPanel` (see below), so the two never drift.
struct TooltipBubble: View {
    let text: String
    var style: TooltipStyle = .init()

    /// The text's natural (unwrapped, single-line) width, measured off-screen. Used to cap
    /// the bubble's width at `min(naturalWidth, maxWidth)` so short labels hug their content
    /// while long ones wrap — which SwiftUI can't express with `fixedSize` alone (a
    /// horizontal `fixedSize` would collapse the wrapped height back to one line).
    @State private var naturalWidth: CGFloat = 0

    var body: some View {
        Text(text)
            .font(style.font)
            .foregroundStyle(style.foreground)
            .lineLimit(style.lineLimit)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(AnimatableTextWidth(
                width: min(naturalWidth, style.maxWidth), measured: naturalWidth > 0))
            .padding(.horizontal, style.horizontalPadding)
            .padding(.vertical, style.verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                    .fill(style.background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                    .strokeBorder(style.border)
            )
            .measuringNaturalWidth(of: text, font: style.font) { naturalWidth = $0 }
    }
}

/// Frames the bubble's text at `width` (unconstrained until `measured`). Being `Animatable`,
/// an animated width change re-runs `body` at every intermediate width, so the text is laid
/// out again each frame — a truncated line reveals more of itself as the bubble grows, rather
/// than jumping to its final layout while only the frame interpolates.
private struct AnimatableTextWidth: ViewModifier, Animatable {
    var width: CGFloat
    let measured: Bool

    var animatableData: CGFloat {
        get { width }
        set { width = newValue }
    }

    func body(content: Content) -> some View {
        content.frame(width: measured ? width : nil, alignment: .leading)
    }
}

// MARK: - Floating panel host

/// A single, reused borderless panel that hosts a `TooltipBubble` above everything else
/// in the app — so a tooltip is never clipped by a ScrollView and never drawn under a web
/// view. Mirrors how the app already floats transient UI with `NSPanel`.
@MainActor
final class TooltipPanel {
    static let shared = TooltipPanel()

    private var panel: NSPanel?

    /// Show `text` anchored to `target` (a rect in screen coordinates): horizontally
    /// centered on the control's mid-line then clamped to the target's screen, placed just
    /// below the control — or flipped above when there isn't room below.
    func show(text: String, style: TooltipStyle, anchor target: NSRect) {
        let host = NSHostingView(rootView: TooltipBubble(text: text, style: style))
        // Measure honoring wrapping: an upper-bound width lets short text hug and long text
        // wrap, and — unlike `fittingSize` with an unbounded proposal — gives a size that
        // matches the bubble actually drawn, so centering isn't thrown off.
        let maxTotal = ceil(style.maxWidth + style.horizontalPadding * 2 + 2)
        host.translatesAutoresizingMaskIntoConstraints = false
        let widthCap = host.widthAnchor.constraint(lessThanOrEqualToConstant: maxTotal)
        widthCap.isActive = true
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        widthCap.isActive = false
        host.translatesAutoresizingMaskIntoConstraints = true
        host.frame = NSRect(origin: .zero, size: size)

        let panel = panel ?? makePanel()
        self.panel = panel
        panel.contentView = host
        panel.setContentSize(size)

        // Bottom-left origin for a given side of the target (screen coords are y-up): the two
        // vertical placements center on the target's mid-x and sit a `gap` above/below it; the
        // two horizontal placements center on its mid-y and sit a `gap` left/right of it.
        func origin(for placement: TooltipPlacement) -> NSPoint {
            switch placement {
            case .bottom: return NSPoint(x: target.midX - size.width / 2, y: target.minY - style.gap - size.height)
            case .top:    return NSPoint(x: target.midX - size.width / 2, y: target.maxY + style.gap)
            case .left:   return NSPoint(x: target.minX - style.gap - size.width, y: target.midY - size.height / 2)
            case .right:  return NSPoint(x: target.maxX + style.gap, y: target.midY - size.height / 2)
            }
        }

        var o = origin(for: style.placement)

        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: target.midX, y: target.midY)) }
            ?? NSScreen.main
        if let vis = screen?.visibleFrame {
            // Does a candidate clear the screen along its *primary* axis (the one the placement
            // pushes the bubble along)? The cross axis is centered and clamped separately below.
            func primaryFits(_ pt: NSPoint) -> Bool {
                style.placement.isVertical
                    ? (pt.y >= vis.minY && pt.y + size.height <= vis.maxY)
                    : (pt.x >= vis.minX && pt.x + size.width <= vis.maxX)
            }
            // Flip to the opposite side when the preferred one spills off screen and the flip fits.
            if !primaryFits(o) {
                let flipped = origin(for: style.placement.opposite)
                if primaryFits(flipped) { o = flipped }
            }
            // Keep the bubble on screen on both axes (cross-axis centering can overflow a corner).
            o.x = min(max(o.x, vis.minX + 4), vis.maxX - size.width - 4)
            o.y = min(max(o.y, vis.minY + 4), vis.maxY - size.height - 4)
        }

        panel.setFrameOrigin(o)
        panel.invalidateShadow() // recompute for the new bubble shape/size on reuse
        if panel.alphaValue == 0 || !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.1
                panel.animator().alphaValue = 1
            }
        }
    }

    func hide() {
        panel?.orderOut(nil)
        panel?.alphaValue = 0
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true // native window shadow, following the bubble's alpha shape
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.transient, .fullScreenAuxiliary, .canJoinAllSpaces]
        return panel
    }
}

// MARK: - Hover modifier

/// Reports the target's screen frame on demand, so the panel can be placed relative to it.
private final class TooltipFrameProxy {
    weak var view: NSView?
    func screenFrame() -> NSRect? {
        guard let view, let window = view.window else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

private struct TooltipFrameReader: NSViewRepresentable {
    let proxy: TooltipFrameProxy
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        proxy.view = v
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct TooltipModifier: ViewModifier {
    let text: String
    var style: TooltipStyle

    @State private var proxy = TooltipFrameProxy()
    @State private var showTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .background(TooltipFrameReader(proxy: proxy))
            .onHover { hovering in
                showTask?.cancel()
                guard hovering, !text.isEmpty else {
                    TooltipPanel.shared.hide()
                    return
                }
                showTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(style.delay * 1_000_000_000))
                    guard !Task.isCancelled, let rect = proxy.screenFrame() else { return }
                    TooltipPanel.shared.show(text: text, style: style, anchor: rect)
                }
            }
            .onDisappear {
                showTask?.cancel()
                TooltipPanel.shared.hide()
            }
    }
}

extension View {
    /// A custom hover tooltip — a `TooltipBubble` floated in a `TooltipPanel` after a short
    /// delay. Pass `nil` or an empty string for no tooltip. Replaces `.help()` where its
    /// long, fixed system delay is a problem.
    func tooltip(_ text: String?, style: TooltipStyle = .init()) -> some View {
        modifier(TooltipModifier(text: text ?? "", style: style))
    }
}

// MARK: - Natural text width

/// The natural, single-line width of some text in a given font — shared by anything that needs
/// to know how wide the untruncated text would be. Each measurer carries its own subtree, so a
/// plain `max`-reduced key stays scoped to that one label.
private struct NaturalTextWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension View {
    /// Reports the natural, single-line width of `text` rendered in `font`, measured off-screen
    /// (a hidden, fixed-size probe). Used by `TooltipBubble` to size itself, and wherever else
    /// the untruncated text width is needed — e.g. detecting truncation to gate a tooltip.
    /// `onChange` fires whenever the measured width changes.
    func measuringNaturalWidth(of text: String, font: Font, _ onChange: @escaping (CGFloat) -> Void) -> some View {
        background(
            Text(text).font(font).lineLimit(1).fixedSize().hidden()
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: NaturalTextWidthKey.self, value: proxy.size.width)
                })
        )
        .onPreferenceChange(NaturalTextWidthKey.self) { onChange($0) }
    }
}

// MARK: - Truncation-aware tooltip

/// The width a label is actually laid out at (its natural width is measured separately via
/// `measuringNaturalWidth`). Each label carries its own subtree, so a plain `max`-reduced key
/// stays scoped to that one label.
private struct AvailableWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Shows a `.tooltip` of the full text only when the label it wraps is too narrow to show it.
/// Measures the width the label is laid out at (`AvailableWidthKey`) against the full text's
/// natural single-line width in `font` (`measuringNaturalWidth`), and reveals the tooltip when
/// the latter exceeds the former.
private struct TruncationTooltipModifier: ViewModifier {
    let fullText: String
    let font: Font
    var style: TooltipStyle

    @State private var available: CGFloat = 0
    @State private var natural: CGFloat = 0

    /// A sub-point slack so a label that fits exactly doesn't flicker a tooltip on rounding.
    private var isTruncated: Bool { !fullText.isEmpty && natural > available + 0.5 }

    func body(content: Content) -> some View {
        content
            // The width the label is given (its own laid-out width, excluding siblings).
            .background(GeometryReader { proxy in
                Color.clear.preference(key: AvailableWidthKey.self, value: proxy.size.width)
            })
            .onPreferenceChange(AvailableWidthKey.self) { available = $0 }
            // …vs. how wide the full text would be if nothing clipped it.
            .measuringNaturalWidth(of: fullText, font: font) { natural = $0 }
            .tooltip(isTruncated ? fullText : nil, style: style)
    }
}

extension View {
    /// A hover tooltip that reveals `text` only when the label it's attached to is actually
    /// truncated — i.e. when `text`'s natural single-line width (in `font`) exceeds the width
    /// the label is laid out at. Attach to any single-line label (tail-truncating, or fixed to
    /// a pre-trimmed display string) to get "show the full value only when it doesn't fit" for
    /// free, independent of how the clipping happens. Pass `nil`/empty `text` for no tooltip.
    /// `font` must match the label's font so the natural-width probe measures the same glyphs.
    func truncationTooltip(_ text: String?, font: Font, style: TooltipStyle = .init()) -> some View {
        modifier(TruncationTooltipModifier(fullText: text ?? "", font: font, style: style))
    }
}

// MARK: - Preview

#Preview("Tooltip bubbles") {
    VStack(alignment: .leading, spacing: 16) {
        TooltipBubble(text: "YouTube")
        TooltipBubble(text: "Hacker News — Front Page")
        TooltipBubble(text: "A very long tab title that wraps onto multiple lines so we can see how the bubble grows to its maximum width and then breaks.")
        TooltipBubble(text: "Custom style", style: TooltipStyle(
            background: .orange.opacity(0.9),
            foreground: .black,
            cornerRadius: 10
        ))
    }
    .padding(40)
    .frame(width: 420, alignment: .leading)
    .background(Color(white: 0.22))
    .preferredColorScheme(.dark)
}
