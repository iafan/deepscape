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
    var items: [Item]
    var selectedIndex: Int?
    var highlightBgColor: Color? = nil
    var highlightFgColor: Color? = nil
    var fgColor: Color = .white
    var headingColor: Color = .white
    var highlightedTabs: Set<Int> = []
    var onSelect: (Int) -> Void
    var onReselect: ((Int) -> Void)?
    var onRightClick: ((Int, NSView, NSEvent) -> Void)? = nil
    var onBackgroundRightClick: ((NSView, NSEvent) -> Void)? = nil
    var accentedIndex: Int? = nil

    @State private var tabFrames: [Int: CGRect] = [:]

    private var fontSize: CGFloat {
        switch style {
        case .large: 15
        case .compact: 13
        case .tiny: 12
        }
    }

    private var verticalPadding: CGFloat {
        switch style {
        case .large: 5
        case .compact: 4
        case .tiny: 3
        }
    }

    private var horizontalPadding: CGFloat {
        switch style {
        case .large: 14
        case .compact: 12
        case .tiny: 10
        }
    }

    @Namespace private var highlight
    @State private var animationsEnabled = false

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                let isSelected = index == selectedIndex
                Button(action: {
                    if isSelected {
                        onReselect?(index)
                    } else {
                        onSelect(index)
                    }
                }) {
                    HStack(spacing: 0) {
                        NotificationDot(visible: highlightedTabs.contains(index), fontSize: fontSize)
                        Group {
                            switch item.content {
                            case .text(let title):
                                Text(title).lineLimit(1).fixedSize()
                            case .image(let name):
                                Image(systemName: name)
                            }
                        }
                    }
                    .font(.system(size: fontSize, weight: .light))
                    .foregroundStyle(isSelected && highlightFgColor != nil ? highlightFgColor! : isSelected ? headingColor : fgColor.opacity(0.7))
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, verticalPadding)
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
                if let highlightBgColor {
                    Capsule().fill(highlightBgColor)
                        .matchedGeometryEffect(id: selectedIndex, in: highlight, isSource: false)
                        .animation(animationsEnabled ? .spring(response: 0.35, dampingFraction: 0.75) : .none, value: selectedIndex)
                } else {
                    Capsule().fill(fgColor.opacity(0.3))
                        .matchedGeometryEffect(id: selectedIndex, in: highlight, isSource: false)
                        .animation(animationsEnabled ? .spring(response: 0.35, dampingFraction: 0.75) : .none, value: selectedIndex)
                }
            }
        }
        .padding(1)
        .background(Capsule().fill(fgColor.opacity(0.06)))
        .onPreferenceChange(TabFramePreference.self) { tabFrames = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(name: "tabBar")
        .overlay {
            if onRightClick != nil || onBackgroundRightClick != nil {
                RightClickArea { view, event in
                    handleRightClick(view: view, event: event)
                }
            }
        }
        .onAppear { DispatchQueue.main.async { animationsEnabled = true } }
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

private struct PulseAnimator: ViewModifier {
    var active: Bool

    func body(content: Content) -> some View {
        if active {
            content.phaseAnimator([1.0, 0.2, 1.0, 0.2, 0.19]) { view, phase in
                view.opacity(phase)
            } animation: { phase in
                phase == 0.19 ? .linear(duration: 1.0) : .easeInOut(duration: 0.15)
            }
        } else {
            content
        }
    }
}

private struct NotificationDot: View {
    var visible: Bool
    var fontSize: CGFloat = 15

    private var dotSize: CGFloat { round(fontSize * 0.5) }
    private var spacing: CGFloat { round(fontSize * 0.3) }
    @State private var width: CGFloat = 0

    var body: some View {
        Circle()
            .fill(.red)
            .frame(width: dotSize, height: dotSize)
            .modifier(PulseAnimator(active: visible))
            .scaleEffect(visible ? 1 : 0)
            .frame(width: width, alignment: .leading)
            .onChange(of: visible) { _, newValue in
                withAnimation(.easeInOut(duration: 0.3)) {
                    width = newValue ? dotSize + spacing : 0
                }
            }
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
