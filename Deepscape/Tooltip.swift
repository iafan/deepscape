import SwiftUI
import AppKit

// MARK: - Style

/// Look-and-timing knobs for a tooltip. The defaults give a compact dark bubble that
/// appears after a short delay — much snappier than SwiftUI's `.help()`, whose system
/// delay is long and fixed.
struct TooltipStyle {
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
        let width = naturalWidth > 0 ? min(naturalWidth, style.maxWidth) : nil

        Text(text)
            .font(style.font)
            .foregroundStyle(style.foreground)
            .lineLimit(style.lineLimit)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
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
            // Off-screen probe: the same text on one line reports its natural width.
            .background(
                Text(text)
                    .font(style.font)
                    .fixedSize()
                    .hidden()
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: TooltipWidthKey.self, value: proxy.size.width)
                    })
            )
            .onPreferenceChange(TooltipWidthKey.self) { naturalWidth = $0 }
    }
}

private struct TooltipWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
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

        // Horizontal: centered on the control's mid-line.
        var x = target.midX - size.width / 2
        // Vertical (screen coords are y-up): default below the control; flip above when the
        // bubble would spill off the bottom of the screen and there's room above.
        var y = target.minY - style.gap - size.height

        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: target.midX, y: target.midY)) }
            ?? NSScreen.main
        if let vis = screen?.visibleFrame {
            if y < vis.minY {
                let above = target.maxY + style.gap
                y = (above + size.height <= vis.maxY) ? above : max(y, vis.minY)
            }
            x = min(max(x, vis.minX + 4), vis.maxX - size.width - 4)
        }

        panel.setFrameOrigin(NSPoint(x: x, y: y))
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

// MARK: - Truncation-aware tooltip

/// The width a label is actually laid out at, vs. the natural single-line width of the full
/// text it's meant to show. Each label carries its own subtree, so a plain `max`-reduced key
/// stays scoped to that one label.
private struct AvailableWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
private struct NaturalWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Shows a `.tooltip` of the full text only when the label it wraps is actually too narrow to
/// show it — decided by measurement, not by a character count. Measures the width the label is
/// laid out at (`AvailableWidthKey`) and the full text's natural single-line width in `font`
/// (`NaturalWidthKey`, via an off-screen probe — the same trick `TooltipBubble` uses), and
/// reveals the tooltip when the latter exceeds the former.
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
            // Off-screen probe: the full text on one line reports its natural width in `font`.
            .background(
                Text(fullText)
                    .font(font)
                    .lineLimit(1)
                    .fixedSize()
                    .hidden()
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: NaturalWidthKey.self, value: proxy.size.width)
                    })
            )
            .onPreferenceChange(AvailableWidthKey.self) { available = $0 }
            .onPreferenceChange(NaturalWidthKey.self) { natural = $0 }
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
