//
//  PaneTreeView.swift
//  Deepscape
//
//  Recursive SwiftUI rendering of a split-view pane tree. A `.split` node lays
//  its children out with draggable (ephemeral) dividers; a `.group` node renders
//  a self-contained pane — its own in-content tab bar plus the selected tab's
//  surface.
//
//  See docs/internal/split-views-plan.md.
//

import SwiftUI

/// Renders a live pane tree. Shared across all panes: one `TabViewStore` owns
/// every tab's surface, and `projectDir` comes from the window.
struct PaneTreeView: View {
    let node: PaneNode
    let store: TabViewStore
    let projectDir: String?
    @ObservedObject var windowController: WindowController

    var body: some View {
        switch node {
        case .group(let group):
            PaneView(group: group, store: store, projectDir: projectDir,
                     windowController: windowController)
        case .split(let split):
            RatioSplitView(node: split) { child in
                PaneTreeView(node: child, store: store, projectDir: projectDir,
                             windowController: windowController)
            }
        case .surface:
            // A bare surface as a tree node (not owned by a tab) isn't produced by the
            // current UI — splits are built from tab groups. Rendered empty for
            // exhaustiveness; hosting a bare surface would need store keying by surface id.
            Color.clear
        }
    }
}

/// Lays child panes out along one axis, sized by `node.ratios`, with draggable
/// dividers that adjust the ratios in memory only (never persisted).
struct RatioSplitView<Child: View>: View {
    @ObservedObject var node: SplitNode
    @ViewBuilder let child: (PaneNode) -> Child

    private let dividerThickness: CGFloat = 4
    private let minFraction: CGFloat = 0.05

    @State private var dragStartRatios: [Double]?
    @State private var hoveredIndex: Int?
    @State private var draggingIndex: Int?

    /// A coordinate space fixed to this split's container. The divider drag is
    /// measured here, NOT in the divider's own (moving) frame — otherwise the
    /// divider trails the pointer and jitters as it re-lays-out mid-drag.
    private var spaceName: String { "split-\(node.id.uuidString)" }

    var body: some View {
        GeometryReader { geo in
            let horizontal = node.orientation == .horizontal
            let axisLength = horizontal ? geo.size.width : geo.size.height
            let dividerCount = max(node.children.count - 1, 0)
            let available = max(axisLength - dividerThickness * CGFloat(dividerCount), 0)

            let layout = horizontal
                ? AnyLayout(HStackLayout(spacing: 0))
                : AnyLayout(VStackLayout(spacing: 0))

            layout {
                ForEach(Array(node.children.enumerated()), id: \.element.id) { index, childNode in
                    let size = CGFloat(node.ratios[safe: index] ?? 0) * available
                    child(childNode)
                        .frame(
                            width: horizontal ? size : nil,
                            height: horizontal ? nil : size
                        )
                    if index < node.children.count - 1 {
                        divider(horizontal: horizontal, index: index, available: available)
                    }
                }
            }
            .coordinateSpace(name: spaceName)
        }
    }

    private func divider(horizontal: Bool, index: Int, available: CGFloat) -> some View {
        // Blends with the panes at rest (theme background); highlights on hover/drag.
        // Stays highlighted for the whole drag even when a fast move outruns the
        // thin divider's hover region.
        let highlighted = hoveredIndex == index || draggingIndex == index
        let color = highlighted
            ? AppSettings.shared.themeColor("colors.selectionBg")
            : AppSettings.shared.themeColor("colors.bg")
        return Rectangle()
            .fill(color)
            .frame(
                width: horizontal ? dividerThickness : nil,
                height: horizontal ? nil : dividerThickness
            )
            .contentShape(Rectangle())
            .onHover { inside in
                hoveredIndex = inside ? index : (hoveredIndex == index ? nil : hoveredIndex)
                if inside {
                    (horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(spaceName))
                    .onChanged { value in
                        let start = dragStartRatios ?? node.ratios
                        if dragStartRatios == nil { dragStartRatios = start }
                        draggingIndex = index
                        guard available > 0 else { return }
                        let translation = horizontal ? value.translation.width : value.translation.height
                        var delta = Double(translation / available)
                        // Clamp so neither neighbor shrinks below the minimum.
                        let minF = Double(minFraction)
                        delta = max(delta, minF - start[index])
                        delta = min(delta, start[index + 1] - minF)
                        var updated = start
                        updated[index] += delta
                        updated[index + 1] -= delta
                        node.ratios = updated
                    }
                    .onEnded { _ in
                        dragStartRatios = nil
                        draggingIndex = nil
                    }
            )
    }
}

/// A single pane: an optional in-content tab bar plus the selected tab's surface.
/// The tab bar reuses the exact `TabBar` configuration ContentView uses for the
/// window, so a pane's tabs look and behave identically to a window's tabs.
struct PaneView: View {
    @ObservedObject var group: TabGroup
    let store: TabViewStore
    let projectDir: String?
    @ObservedObject var windowController: WindowController

    private var toolbarHeight: CGFloat {
        switch group.toolbarStyle {
        case .large: 52
        case .compact: 38
        case .tiny: 30
        }
    }

    /// Fixed width of a vertical (left/right) tab menu. Independent of toolbar size —
    /// size only changes tab-button size. Phase 2 will make this draggable/configurable.
    private let verticalToolbarWidth: CGFloat = 200

    /// Top inset for a LEFT vertical strip so its tabs clear the window traffic lights.
    private var leftStripTopInset: CGFloat {
        group.toolbarPosition == .left && !windowController.trafficLightsHidden ? 28 : 0
    }

    /// Breathing room between a vertical sidebar's tabs and the pane edges, so the
    /// strip doesn't touch the sides (mirrors the horizontal strip's top/bottom margin).
    private let verticalStripInset: CGFloat = 8

    private var toolbarColorScheme: ColorScheme {
        AppSettings.shared.toolbarColorScheme(forSelectedTab: group.selectedTab)
    }

    private var contentColorScheme: ColorScheme {
        AppSettings.shared.contentColorScheme(forSelectedTab: group.selectedTab)
    }

    /// Whether this pane is the window's active pane. Only the active pane shows the
    /// focused tab-highlight, so a split reads like several independent windows.
    private var isActivePane: Bool {
        windowController.activeGroupID == group.id
    }

    var body: some View {
        paneLayout
            .background(AppSettings.shared.themeColor("colors.bg", for: toolbarColorScheme))
            // Report this pane's window-relative frame so keyboard navigation can treat
            // panes like windows (converted to screen coords live, at navigation time).
            .background(PaneFrameReporter { group.frameInWindow = $0 })
            // Each pane owns its color scheme (from its selected tab's toolbar style).
            .preferredColorScheme(toolbarColorScheme)
    }

    /// Arranges the tab strip and content according to `group.toolbarPosition`.
    /// Top/bottom stack vertically; left/right place a vertical strip beside the content.
    @ViewBuilder private var paneLayout: some View {
        if group.toolbarHidden {
            paneContent
        } else {
            switch group.toolbarPosition {
            case .top:
                VStack(spacing: 0) { tabStrip; paneContent }
            case .bottom:
                VStack(spacing: 0) { paneContent; tabStrip }
            case .left:
                HStack(spacing: 0) { tabStrip; paneContent }
            case .right:
                HStack(spacing: 0) { paneContent; tabStrip }
            }
        }
    }

    @ViewBuilder private var paneContent: some View {
        ZStack {
            AppSettings.shared.themeColor("colors.bg", for: contentColorScheme)
            if let tab = group.selectedTab {
                switch tab.pane {
                case .surface:
                    TabContentContainerView(
                        store: store,
                        selectedTab: tab,
                        projectDir: projectDir,
                        style: contentColorScheme == .light ? "light" : "dark",
                        isActive: isActivePane && windowController.isWindowFocused
                    )
                    paneStartOverlays
                case .split, .group:
                    // The tab is subdivided — render its nested pane tree in place of a
                    // single surface. Recurses back through PaneTreeView → PaneView.
                    PaneTreeView(node: tab.pane, store: store, projectDir: projectDir,
                                 windowController: windowController)
                }
            }
        }
    }

    private var tabStrip: some View {
        ZStack {
            AppSettings.shared.themeColor("colors.bg", for: toolbarColorScheme)
            TabStripView(
                tabs: group.tabs,
                selectedTabID: group.selectedTabID,
                toolbarStyle: group.toolbarStyle,
                toolbarPosition: group.toolbarPosition,
                colorScheme: toolbarColorScheme,
                // Only the active pane of a focused window shows the focused highlight.
                isWindowFocused: windowController.isWindowFocused && isActivePane,
                accentedIndex: group.accentedIndex,
                onSelect: { index in
                    windowController.activeGroupID = group.id
                    group.select(group.tabs[index].id)
                },
                onAddTab: { windowController.addTab(to: group) },
                onRightClick: { index, view, event in
                    windowController.showPaneTabContextMenu(group: group, tabIndex: index, from: view, event: event)
                },
                onBackgroundRightClick: { view, event in
                    windowController.showPaneBackgroundMenu(group: group, from: view, event: event)
                }
            )
            // Inset the vertical strip so it doesn't touch the pane edges.
            .padding(group.toolbarPosition.isVertical ? verticalStripInset : 0)
            // Keep a left sidebar's tabs clear of the window traffic lights.
            .padding(.top, leftStripTopInset)
        }
        .frame(
            width: group.toolbarPosition.isVertical ? verticalToolbarWidth : nil,
            height: group.toolbarPosition.isVertical ? nil : toolbarHeight
        )
    }

    /// Start-pane choosers for blank tabs, mirroring ContentView.
    @ViewBuilder private var paneStartOverlays: some View {
        if let tab = group.selectedTab, tab.surface?.app == .new {
            StartPane(
                bgColor: AppSettings.shared.themeColor("colors.bg", for: contentColorScheme),
                fgColor: AppSettings.shared.themeColor("colors.fg", for: contentColorScheme),
                isActive: isActivePane && windowController.isWindowFocused,
                onBrowser: { setSelected { $0.title = "Browser"; $0.updateSurface { $0.app = .browser } } },
                onTerminal: { setSelected { $0.title = "Terminal"; $0.updateSurface { $0.app = .terminal } } }
            )
        } else if let tab = group.selectedTab, tab.surface?.app == .browser, tab.surface?.url == nil {
            BrowserStartPane(
                bgColor: AppSettings.shared.themeColor("colors.bg", for: contentColorScheme),
                fgColor: AppSettings.shared.themeColor("colors.fg", for: contentColorScheme),
                isActive: isActivePane && windowController.isWindowFocused
            ) { url, title in
                setSelected { $0.title = title; $0.updateSurface { $0.url = url } }
            }
        }
    }

    private func setSelected(_ mutate: (inout Tab) -> Void) {
        guard let index = group.tabs.firstIndex(where: { $0.id == group.selectedTabID }) else { return }
        mutate(&group.tabs[index])
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// Reports its frame in its window's base coordinate system whenever it lays out
/// or its window changes. Window-relative (not screen) so it stays valid across
/// window moves — callers convert to screen coords live via `window.convertToScreen`.
struct PaneFrameReporter: NSViewRepresentable {
    let onFrame: (CGRect) -> Void

    func makeNSView(context: Context) -> NSView {
        FrameReportingView(onFrame: onFrame)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? FrameReportingView)?.onFrame = onFrame
    }

    private final class FrameReportingView: NSView {
        var onFrame: (CGRect) -> Void
        private var lastReported: CGRect = .zero

        init(onFrame: @escaping (CGRect) -> Void) {
            self.onFrame = onFrame
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            report()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        private func report() {
            guard window != nil else { return }
            // Window base coordinates (independent of the window's screen position).
            let inWindow = convert(bounds, to: nil)
            guard inWindow != lastReported else { return }
            lastReported = inWindow
            onFrame(inWindow)
        }
    }
}
