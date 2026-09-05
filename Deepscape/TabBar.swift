//
//  TabBar.swift
//  Deepscape
//

import SwiftUI

struct TabBar: View {
    enum Style: String, CaseIterable {
        case large, compact, tiny
    }

    enum ItemContent {
        case text(String)
        case image(systemName: String)
    }

    struct Item {
        var content: ItemContent
    }

    var style: Style
    /// Layout axis: `.horizontal` (top/bottom edges) or `.vertical` (left/right sidebar).
    var axis: Axis = .horizontal
    var items: [Item]
    var selectedIndex: Int?
    var highlightBgColor: Color? = nil
    var highlightFgColor: Color? = nil
    var fgColor: Color = .white
    var headingColor: Color = .white
    /// The strip's background color — used for the edge fade gradients that hint at
    /// scrolled-away tabs. Defaults to clear (no visible fade).
    var backgroundColor: Color = .clear
    /// The selection color, used for the attention outlines and scroll-indicator arrows.
    /// Passed in (rather than read from AppSettings) so this view stays previewable.
    var selectionColor: Color = .white
    /// Whether to animate the moving selection pill. Passed in from the app's settings.
    var animateSelection: Bool = false
    /// Per-window color overrides (from window personalization). Each is `nil` to keep the
    /// default: the panel behind the tabs, the rest fill behind non-selected tabs (none by
    /// default), the non-selected label color, the selected pill fill, and the selected
    /// label color.
    var tabBarBackgroundColor: Color? = nil
    var inactiveButtonBackgroundColor: Color? = nil
    var inactiveButtonTextColor: Color? = nil
    var activeButtonBackgroundColor: Color? = nil
    var activeButtonTextColor: Color? = nil
    var highlightedTabs: Set<Int> = []
    /// When true, the strip's tabs render de-emphasized (inactive pane / unfocused
    /// window). The attention outlines stay fully opaque on top regardless.
    var dimmed: Bool = false
    /// Fires on every tab click, including a click on the already-selected tab.
    var onSelect: (Int) -> Void
    var onRightClick: ((Int, NSView, NSEvent) -> Void)? = nil
    var onBackgroundRightClick: ((NSView, NSEvent) -> Void)? = nil
    var accentedIndex: Int? = nil

    @State private var tabFrames: [Int: CGRect] = [:]
    /// A leading-edge probe's frame in the scroll viewport's coordinate space; its
    /// negative origin is the scroll offset. Drives the edge fade gradients.
    @State private var scrollProbeFrame: CGRect = .zero

    /// Length of an edge fade gradient (shown whenever tabs overflow that edge).
    private let fadeLength: CGFloat = 24

    static func fontSize(for style: Style) -> CGFloat {
        switch style {
        case .large: 15
        case .compact: 13
        case .tiny: 12
        }
    }

    static func verticalPadding(for style: Style) -> CGFloat {
        switch style {
        case .large: 5
        case .compact: 4
        case .tiny: 3
        }
    }

    static func horizontalPadding(for style: Style) -> CGFloat {
        switch style {
        case .large: 14
        case .compact: 12
        case .tiny: 10
        }
    }

    /// Inset between the tab buttons and the enclosing panel background. Same in
    /// both axes — the only layout difference is HStack vs VStack.
    static let panelPadding: CGFloat = 1

    /// Intrinsic height of a horizontal strip at a given style: the pill height
    /// (text line height + vertical button padding) plus the panel padding on each
    /// side. Callers that give the strip a fixed frame use this so the buttons fit
    /// fully instead of being trimmed.
    static func intrinsicHeight(for style: Style) -> CGFloat {
        fontSize(for: style) * 1.2 + verticalPadding(for: style) * 2 + panelPadding * 2
    }

    private var fontSize: CGFloat { Self.fontSize(for: style) }
    private var verticalPadding: CGFloat { Self.verticalPadding(for: style) }
    private var horizontalPadding: CGFloat { Self.horizontalPadding(for: style) }
    private var panelPadding: CGFloat { Self.panelPadding }

    /// A tab button is always a pill (Capsule): its corner radius is half its height.
    /// Measured from a laid-out tab frame, with a font-based estimate before layout.
    private var pillRadius: CGFloat {
        let measured = tabFrames.values.first?.height ?? 0
        let height = measured > 0 ? measured : fontSize * 1.2 + verticalPadding * 2
        return height / 2
    }

    /// Panel behind all buttons, concentric with the pills: radius = pill radius +
    /// padding. A horizontal strip's Capsule already yields exactly this; a vertical
    /// strip needs a rounded rectangle since a Capsule would round its long sides.
    private var panelShape: AnyShape {
        axis == .vertical
            ? AnyShape(RoundedRectangle(cornerRadius: pillRadius + panelPadding, style: .continuous))
            : AnyShape(Capsule())
    }

    @Namespace private var highlight
    @State private var animationsEnabled = false

    var body: some View {
        let axisIsVertical = axis == .vertical
        let layout = axisIsVertical
            ? AnyLayout(VStackLayout(spacing: 1))
            : AnyLayout(HStackLayout(spacing: 1))
        let strip = layout {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                let isSelected = index == selectedIndex
                Button(action: {
                    onSelect(index)
                }) {
                    Group {
                        switch item.content {
                        case .text(let title):
                            // Horizontal tabs size to their text; vertical rows fill
                            // the sidebar width and truncate instead.
                            if axis == .vertical {
                                Text(title).lineLimit(1).truncationMode(.tail)
                            } else {
                                Text(title).lineLimit(1).fixedSize()
                            }
                        case .image(let name):
                            Image(systemName: name)
                        }
                    }
                    .font(.system(size: fontSize, weight: .light))
                    .foregroundStyle(
                        isSelected
                            ? (activeButtonTextColor ?? highlightFgColor ?? headingColor)
                            : (inactiveButtonTextColor ?? fgColor.opacity(0.7))
                    )
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, verticalPadding)
                    .frame(maxWidth: axis == .vertical ? .infinity : nil, alignment: .leading)
                    .contentShape(Rectangle())
                    .matchedGeometryEffect(id: index, in: highlight, isSource: true)
                }
                .buttonStyle(.plain)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: TabFramePreference.self,
                            value: [index: geo.frame(in: .named("tabBar"))]
                        )
                    }
                )
                .background {
                    // A per-window rest fill behind every non-selected tab (off by default).
                    if let inactiveButtonBackgroundColor, !isSelected {
                        Capsule().fill(inactiveButtonBackgroundColor)
                    }
                    if accentedIndex == index && !isSelected {
                        if let highlightBgColor {
                            Capsule().fill(highlightBgColor.opacity(0.2))
                        } else {
                            Capsule().fill(fgColor.opacity(0.05))
                        }
                    }
                }
            }
        }
        .background {
            if let selectedIndex {
                // An explicit override wins; otherwise the focused-highlight color, then
                // the neutral fallback pill.
                Capsule().fill(activeButtonBackgroundColor ?? highlightBgColor ?? fgColor.opacity(0.3))
                    .matchedGeometryEffect(id: selectedIndex, in: highlight, isSource: false)
                    .animation(animationsEnabled && animateSelection ? .spring(response: 0.35, dampingFraction: 0.75) : .none, value: selectedIndex)
            }
        }
        .padding(panelPadding)
        // Always darken the area behind the tabs (never lighten it), so in dark mode —
        // where the foreground is light — the panel doesn't read as a lighter patch. A
        // per-window override replaces the wash outright.
        .background(panelShape.fill(tabBarBackgroundColor ?? Color.black.opacity(0.06)))
        // Dim the tabs themselves when inactive; the attention outlines below are
        // layered after this so they stay fully opaque.
        .opacity(dimmed ? 0.5 : 1)

        // The bar owns its own scrolling: it fills the space it is given and scrolls
        // its tabs within it (no visible indicators) — a horizontal bar scrolls
        // horizontally, a vertical one vertically — so a long tab list never grows
        // the bar or pushes sibling content aside. When the tabs fit, they fill the
        // cross axis and stay centered (horizontal) or top-aligned (vertical).
        //
        // The "tabBar" coordinate space, tab-frame capture, and the overlays are all
        // pinned to the viewport-sized frame *inside* the scroll content, so they
        // scroll with the tabs and stay aligned whether the tabs overflow or are
        // centered in extra space.
        return GeometryReader { geo in
            let viewport = axisIsVertical ? geo.size.height : geo.size.width
            // Content length comes from the (reliable) tab frames; the scroll offset comes
            // from a leading probe measured in the ScrollView's coordinate space, whose
            // origin goes negative as you scroll.
            let contentEnd = tabFrames.values.map { axisIsVertical ? $0.maxY : $0.maxX }.max() ?? 0
            let contentLength = contentEnd + panelPadding
            let offset = max(0, axisIsVertical ? -scrollProbeFrame.minY : -scrollProbeFrame.minX)
            let leadingHidden = offset
            let trailingHidden = max(0, contentLength - viewport - offset)
            // A notification tab is (partially) hidden past an edge when its frame
            // extends beyond the visible window [offset, offset + viewport].
            let notifiedLeading = highlightedTabs.contains { idx in
                guard let f = tabFrames[idx] else { return false }
                return (axisIsVertical ? f.minY : f.minX) < offset - 1
            }
            let notifiedTrailing = highlightedTabs.contains { idx in
                guard let f = tabFrames[idx] else { return false }
                return (axisIsVertical ? f.maxY : f.maxX) > offset + viewport + 1
            }

            ScrollView(axisIsVertical ? .vertical : .horizontal, showsIndicators: false) {
                strip
                    .frame(
                        minWidth: geo.size.width,
                        minHeight: geo.size.height,
                        alignment: axisIsVertical ? .top : .center
                    )
                    .coordinateSpace(name: "tabBar")
                    // Attention outlines: an inset frame in the selection color with
                    // background-colored spacing inside (theme-aware, spatial-navigation
                    // border style), drawn at full opacity above the dimmed tabs.
                    .overlay {
                        ForEach(Array(highlightedTabs), id: \.self) { index in
                            if let frame = tabFrames[index] {
                                ZStack {
                                    Capsule().strokeBorder(backgroundColor, lineWidth: 3)
                                    Capsule().strokeBorder(selectionColor, lineWidth: 1.5)
                                }
                                .frame(width: frame.width, height: frame.height)
                                .position(x: frame.midX, y: frame.midY)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    .overlay {
                        if onRightClick != nil || onBackgroundRightClick != nil {
                            RightClickArea { view, event in
                                handleRightClick(view: view, event: event)
                            }
                        }
                    }
                    .onPreferenceChange(TabFramePreference.self) { tabFrames = $0 }
                    // A 1pt probe pinned to the content's leading edge; its position in
                    // the ScrollView's coordinate space is the scroll offset.
                    .overlay(alignment: axisIsVertical ? .top : .leading) {
                        GeometryReader { p in
                            Color.clear.preference(
                                key: ScrollContentFramePreference.self,
                                value: p.frame(in: .named("tabBarScroll"))
                            )
                        }
                        .frame(width: 1, height: 1)
                    }
                    .onPreferenceChange(ScrollContentFramePreference.self) { scrollProbeFrame = $0 }
            }
            .coordinateSpace(name: "tabBarScroll")
            // Fade the edges when tabs are scrolled out of view on that side.
            .overlay(alignment: axisIsVertical ? .top : .leading) {
                edgeFade(leading: true, hidden: leadingHidden, vertical: axisIsVertical)
            }
            .overlay(alignment: axisIsVertical ? .bottom : .trailing) {
                edgeFade(leading: false, hidden: trailingHidden, vertical: axisIsVertical)
            }
            // Point a triangle toward a notification tab hidden past that edge, inviting
            // the user to scroll that way.
            .overlay(alignment: axisIsVertical ? .top : .leading) {
                notificationArrow(leading: true, vertical: axisIsVertical, visible: notifiedLeading)
            }
            .overlay(alignment: axisIsVertical ? .bottom : .trailing) {
                notificationArrow(leading: false, vertical: axisIsVertical, visible: notifiedTrailing)
            }
        }
        // A horizontal strip refuses to shrink below its content: minHeight also
        // raises the view's ideal height, so a host that lets it hug (rather than
        // forcing a height) gets exactly the content height. The tabs inside fill
        // whatever height the strip is given. Vertical strips size to their width
        // and fill the available height, so they impose no minimum here.
        .frame(minHeight: axisIsVertical ? nil : Self.intrinsicHeight(for: style))
        .onAppear { DispatchQueue.main.async { animationsEnabled = true } }
    }

    /// A fade-out gradient hugging one edge of the scroll viewport, ramping from the
    /// strip's background color (fully opaque at the edge) to clear. It has a fixed
    /// length and is shown only when tabs are scrolled past that edge.
    @ViewBuilder
    private func edgeFade(leading: Bool, hidden: CGFloat, vertical: Bool) -> some View {
        if hidden > 0 {
            LinearGradient(
                colors: [backgroundColor, backgroundColor.opacity(0)],
                startPoint: vertical ? (leading ? .top : .bottom) : (leading ? .leading : .trailing),
                endPoint: vertical ? (leading ? .bottom : .top) : (leading ? .trailing : .leading)
            )
            .frame(width: vertical ? nil : fadeLength, height: vertical ? fadeLength : nil)
            .allowsHitTesting(false)
        }
    }

    /// A small triangle pointing toward the given edge, shown over the fade when a
    /// notification tab is scrolled past that edge. Uses the selection color to match
    /// the notification outline.
    @ViewBuilder
    private func notificationArrow(leading: Bool, vertical: Bool, visible: Bool) -> some View {
        if visible {
            let symbol = vertical
                ? (leading ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                : (leading ? "arrowtriangle.left.fill" : "arrowtriangle.right.fill")
            ZStack {
                // A slightly larger background-colored copy forms a theme-aware outline.
                Image(systemName: symbol).foregroundStyle(backgroundColor).scaleEffect(1.7)
                Image(systemName: symbol).foregroundStyle(selectionColor)
            }
            .font(.system(size: 8))
            .padding(vertical ? .vertical : .horizontal, 2)
            .allowsHitTesting(false)
        }
    }

    private func handleRightClick(view: NSView, event: NSEvent) {
        let locationInView = view.convert(event.locationInWindow, from: nil)
        // NSView Y is flipped relative to SwiftUI
        let point = CGPoint(x: locationInView.x, y: view.bounds.height - locationInView.y)
        for (index, frame) in tabFrames {
            if frame.contains(point) {
                onRightClick?(index, view, event)
                return
            }
        }
        onBackgroundRightClick?(view, event)
    }
}

private struct TabFramePreference: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

private struct ScrollContentFramePreference: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

private struct RightClickArea: NSViewRepresentable {
    var action: (NSView, NSEvent) -> Void

    func makeNSView(context: Context) -> RightClickAreaView {
        let view = RightClickAreaView()
        view.action = action
        return view
    }

    func updateNSView(_ nsView: RightClickAreaView, context: Context) {
        nsView.action = action
    }
}

private class RightClickAreaView: NSView {
    var action: ((NSView, NSEvent) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Only capture right-clicks; let left-clicks pass through
        guard let event = NSApp.currentEvent, event.type == .rightMouseDown else { return nil }
        return super.hitTest(point)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        action?(self, event)
    }
}

private struct TabBarPreview: View {
    static let items: [TabBar.Item] = [
        .init(content: .text("YouTube")),
        .init(content: .text("Reddit")),
        .init(content: .text("Hacker News")),
    ]

    @State private var selectedIndices: [TabBar.Style: Int] = [
        .large: 0, .compact: 0, .tiny: 0,
    ]
    @State private var showNotification = false

    var body: some View {
        VStack(spacing: 40) {
            ForEach(TabBar.Style.allCases, id: \.self) { style in
                VStack(spacing: 4) {
                    Text(style.rawValue.capitalized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TabBar(
                        style: style,
                        items: Self.items,
                        selectedIndex: selectedIndices[style],
                        highlightBgColor: style == .compact ? .orange : nil,
                        highlightedTabs: showNotification ? [1] : [],
                        onSelect: { selectedIndices[style] = $0 },
                        accentedIndex: style == .large ? 2 : nil
                    )
                    // TabBar fills its space and scrolls internally; give it a height in the preview.
                    .frame(height: 44)
                    .opacity(style == .tiny ? 0.5 : 1)
                }
            }
            VStack(spacing: 4) {
                Text("Empty")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TabBar(
                    style: .large,
                    items: [.init(content: .image(systemName: "plus"))],
                    onSelect: { _ in }
                )
                .frame(height: 44)
            }
            Button(showNotification ? "Clear Notification" : "Notify Reddit") {
                showNotification.toggle()
            }
        }
        .padding(40)
        .frame(width: 500)
        .preferredColorScheme(.dark)
    }
}

#Preview {
    TabBarPreview()
}
