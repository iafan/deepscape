//
//  LayoutTreeWindow.swift
//  Deepscape
//
//  A live, read-only outline of the whole session's layout: each open window, its
//  scene, and the groups / splits / leaf panes nested inside. Shown as a floating
//  tool window from Layout ▸ Show Tree. It rebuilds whenever the session is marked
//  dirty (split, close, rename, cwd change, window open/close) via
//  `SessionManager.didChange`, so it always mirrors the current structure.
//

import AppKit
import Combine
import SwiftUI

// MARK: - Snapshot model

/// One immutable node in the rendered tree. Ids come from the underlying live objects
/// (group / split / surface / tab), so a rebuild diffs cleanly and keeps the outline's
/// expansion state across updates.
struct LayoutTreeNode: Identifiable {
    let id: String
    let label: String
    let systemImage: String
    let detail: String?
    /// Optional SF Symbol shown right after the label (e.g. a group's hidden-toolbar mark).
    var badge: String? = nil
    /// Whether to accent the row (the focused surface's tab).
    let accented: Bool
    let children: [LayoutTreeNode]
    /// Row action, when the row is clickable: a window activates itself; a group and a
    /// tab bring their window front and focus that pane (a tab also selects itself,
    /// revealing it through any nested parents). nil for non-interactive rows (split,
    /// surface leaf).
    var activate: (() -> Void)? = nil
    /// Builds the row's context menu on right/control-click (window, group, and tab rows
    /// reuse the same menus the app shows in place); nil for non-eligible rows.
    var menu: (() -> NSMenu?)? = nil

    /// nil for leaves, so `List`/`OutlineGroup` draws no disclosure triangle.
    var childrenOrNil: [LayoutTreeNode]? { children.isEmpty ? nil : children }
}

/// Observable snapshot driving `LayoutTreeView`. Subscribes to `SessionManager.didChange`
/// and rebuilds (debounced, so bursts coalesce and reads land after the mutation).
@MainActor
final class LayoutTreeModel: ObservableObject {
    @Published private(set) var roots: [LayoutTreeNode] = []
    /// Ids of rows the user has collapsed. Everything is expanded by default (an empty
    /// set), and a collapse survives the live rebuilds since ids are stable.
    @Published var collapsed: Set<String> = []
    private var cancellable: AnyCancellable?

    /// Two-way expansion state for a row, defaulting to expanded.
    func expansion(_ id: String) -> Binding<Bool> {
        Binding(
            get: { [weak self] in !(self?.collapsed.contains(id) ?? false) },
            set: { [weak self] expanded in
                if expanded { self?.collapsed.remove(id) } else { self?.collapsed.insert(id) }
            }
        )
    }

    init() {
        cancellable = SessionManager.shared.didChange
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] in self?.rebuild() }
    }

    /// Rebuild the snapshot from the live windows. Ordered by window number (creation
    /// order) — a stable key — so a window doesn't jump around the tree when clicking it
    /// raises it in the z-order.
    func rebuild() {
        let controllers = WindowController.allControllers
            .filter { $0.window != nil }
            .sorted { ($0.window?.windowNumber ?? 0) < ($1.window?.windowNumber ?? 0) }
        // The one surface with focus: the selected tab of the focused window's active
        // pane. Prefer the key window, else the frontmost app window (by z-order) so the
        // highlight stays put while this (utility) tool window itself holds key.
        let frontmost = NSApp.orderedWindows.compactMap { window in
            controllers.first { $0.window === window }
        }.first
        let focusController = controllers.first { $0.window?.isKeyWindow == true } ?? frontmost
        let focusedTabID = focusController?.activeGroup.selectedTabID

        roots = controllers.map { controller in
            LayoutTreeNode(
                id: ObjectIdentifier(controller).debugDescription,
                label: controller.window?.title ?? "Window",
                systemImage: "macwindow",
                detail: nil,
                accented: controller === focusController,
                children: [Self.node(controller.rootPane, in: controller, focusedTabID: focusedTabID)],
                activate: { [weak controller] in
                    controller?.window?.makeKeyAndOrderFront(nil)
                    NSApp.activate(ignoringOtherApps: true)
                },
                menu: { [weak controller] in controller?.buildToolbarMenu() }
            )
        }
    }

    // MARK: Tree walk

    private static func node(_ pane: PaneNode, in controller: WindowController,
                             focusedTabID: UUID?) -> LayoutTreeNode {
        switch pane {
        case .surface(let surface):
            return LayoutTreeNode(
                id: surface.id.uuidString,
                label: appName(surface.app),
                systemImage: icon(surface.app),
                detail: surface.browserURL?.absoluteString,
                accented: false,
                children: []
            )

        case .split(let split):
            let vertical = split.orientation == .vertical
            return LayoutTreeNode(
                id: split.id.uuidString,
                label: "Split · \(vertical ? "Vertical" : "Horizontal")",
                systemImage: vertical ? "rectangle.split.1x2" : "rectangle.split.2x1",
                detail: "\(split.children.count) panes",
                accented: false,
                children: split.children.map { node($0, in: controller, focusedTabID: focusedTabID) }
            )

        case .group(let group):
            let count = group.tabs.count
            return LayoutTreeNode(
                id: group.id.uuidString,
                label: "Group",
                systemImage: "rectangle.stack",
                detail: "\(count) tab\(count == 1 ? "" : "s")",
                badge: group.toolbarHidden ? "eye.slash" : nil,
                accented: false,
                children: group.tabs.map { tabNode($0, in: group, controller: controller, focusedTabID: focusedTabID) },
                // Clicking a group activates that pane (like clicking its tab bar), keeping
                // its current tab selected.
                activate: { [weak controller, weak group] in
                    guard let controller, let group else { return }
                    focus(group, selectTab: nil, in: controller)
                },
                menu: { [weak controller, weak group] in
                    guard let controller, let group else { return nil }
                    return controller.buildCurrentPaneMenu(for: group)
                }
            )
        }
    }

    private static func tabNode(_ tab: Tab, in group: TabGroup, controller: WindowController,
                                focusedTabID: UUID?) -> LayoutTreeNode {
        // A tab is always denoted by the pill icon, regardless of whether it holds a
        // single surface or a nested split/group; a subdivided tab shows that layout
        // beneath it as children. The single focused surface's tab is accented.
        let focused = tab.id == focusedTabID
        let children: [LayoutTreeNode]
        switch tab.pane {
        case .surface: children = []
        case .split, .group: children = [node(tab.pane, in: controller, focusedTabID: focusedTabID)]
        }
        return LayoutTreeNode(
            id: tab.id.uuidString,
            label: tab.title,
            systemImage: "capsule",
            detail: focused ? "focused" : nil,
            accented: focused,
            children: children,
            activate: { [weak controller, weak group] in
                guard let controller, let group else { return }
                focus(group, selectTab: tab.id, in: controller)
            },
            menu: { [weak controller, weak group] in
                guard let controller, let group else { return nil }
                return controller.buildPaneTabMenu(for: tab, in: group)
            }
        )
    }

    /// Bring `controller`'s window to front and activate `group`'s pane. Reveals `group`
    /// by selecting every ancestor tab on the path to it (so a nested pane isn't left
    /// hidden behind unselected parents); when `selectTab` is given, selects it too.
    private static func focus(_ group: TabGroup, selectTab: UUID?, in controller: WindowController) {
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        for (ancestor, ancestorTabID) in revealPath(controller.rootPane, target: group) ?? [] {
            ancestor.select(ancestorTabID)
        }
        if let selectTab { group.select(selectTab) }
        controller.activatePane(group)
    }

    /// The `(group, tabID)` selections needed to make `target` visible from `node`: at
    /// each ancestor group on the path, the tab whose pane subtree contains `target`.
    /// Splits show all children, so they contribute no selection. Returns nil if `target`
    /// isn't in this subtree; an empty array if `node` already is `target`.
    private static func revealPath(_ node: PaneNode, target: TabGroup) -> [(TabGroup, UUID)]? {
        switch node {
        case .surface:
            return nil
        case .group(let group):
            if group === target { return [] }
            for tab in group.tabs {
                if let deeper = revealPath(tab.pane, target: target) {
                    return [(group, tab.id)] + deeper
                }
            }
            return nil
        case .split(let split):
            for child in split.children {
                if let deeper = revealPath(child, target: target) { return deeper }
            }
            return nil
        }
    }

    private static func icon(_ app: TabApp) -> String {
        switch app {
        case .new: return "plus.square"
        case .browser: return "globe"
        case .terminal: return "terminal"
        case .plugin: return "puzzlepiece.extension"
        case .detachedPlaceholder: return "rectangle.on.rectangle.slash"
        }
    }

    private static func appName(_ app: TabApp) -> String {
        switch app {
        case .new: return "New"
        case .browser: return "Browser"
        case .terminal: return "Terminal"
        case .plugin(let id): return "Plugin · \(id)"
        case .detachedPlaceholder: return "Detached"
        }
    }
}

// MARK: - View

struct LayoutTreeView: View {
    @ObservedObject var model: LayoutTreeModel

    private var bg: Color { AppSettings.shared.globalTheme.bg }

    var body: some View {
        Group {
            if model.roots.isEmpty {
                ContentUnavailableView("No Windows", systemImage: "macwindow",
                                       description: Text("Open a window to see its layout."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(bg)
            } else {
                List {
                    // Explicit DisclosureGroups (rather than List's `children:`) so the tree
                    // starts fully expanded; `model.collapsed` tracks the user's collapses.
                    ForEach(model.roots) { node in
                        LayoutTreeRow(node: node, model: model)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .background(bg)
            }
        }
        .frame(minWidth: 260, minHeight: 200)
    }
}

/// One row and (recursively) its subtree. A node with children is a `DisclosureGroup`
/// bound to `model.expansion(id)`, so the whole tree is expanded by default.
private struct LayoutTreeRow: View {
    let node: LayoutTreeNode
    @ObservedObject var model: LayoutTreeModel

    // Deepscape theme colors (not the OS system colors), so the window matches the
    // preferred light/dark style from settings like every other Deepscape window.
    private var fg: Color { AppSettings.shared.globalTheme.fg }
    private var secondary: Color { fg.opacity(0.5) }
    private var accent: Color { AppSettings.shared.globalTheme.color("colors.selectionBg") }

    var body: some View {
        if let children = node.childrenOrNil {
            DisclosureGroup(isExpanded: model.expansion(node.id)) {
                ForEach(children) { LayoutTreeRow(node: $0, model: model) }
            } label: {
                label
            }
        } else {
            label
        }
    }

    @ViewBuilder private var label: some View {
        if let activate = node.activate {
            // Clickable rows (window / group / tab) focus their target.
            Button(action: activate) { rowContent }
                .buttonStyle(.plain)
                .onHover { hovering in
                    if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                }
        } else {
            rowContent
        }
    }

    private var rowContent: some View {
        HStack(spacing: 6) {
            Image(systemName: node.systemImage)
                .foregroundStyle(node.accented ? accent : secondary)
                .frame(width: 18)
            Text(node.label)
                .foregroundStyle(node.accented ? accent : fg)
                .lineLimit(1)
            if let badge = node.badge {
                Image(systemName: badge)
                    .font(.caption)
                    .foregroundStyle(secondary)
            }
            Spacer(minLength: 4)
            if let detail = node.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .contentShape(Rectangle())
        // Right/control-click shows the row's own context menu (window / group / tab),
        // reusing the app's in-place menus. The catcher passes left-clicks and hover
        // through so the row's activation button still works.
        .overlay { if let menu = node.menu { RightClickCatcher(menu: menu) } }
    }
}

/// Transparent overlay that shows `menu` on right/control-click and lets every other
/// event (left-click, hover, scroll) fall through to the SwiftUI content beneath.
private struct RightClickCatcher: NSViewRepresentable {
    let menu: () -> NSMenu?

    func makeNSView(context: Context) -> NSView { CatcherView(menu: menu) }
    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? CatcherView)?.menuProvider = menu
    }

    private final class CatcherView: NSView {
        var menuProvider: () -> NSMenu?
        init(menu: @escaping () -> NSMenu?) {
            self.menuProvider = menu
            super.init(frame: .zero)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        // Only claim right-clicks and control-clicks; return nil for everything else so
        // the underlying button/hover keeps working.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            switch event.type {
            case .rightMouseDown, .rightMouseUp:
                return super.hitTest(point)
            case .leftMouseDown, .leftMouseUp:
                return event.modifierFlags.contains(.control) ? super.hitTest(point) : nil
            default:
                return nil
            }
        }

        override func menu(for event: NSEvent) -> NSMenu? { menuProvider() }
    }
}

// MARK: - Window

/// Owns the single Layout Tree tool window and its live model. `show()` creates the
/// window on first use and brings it forward thereafter.
@MainActor
final class LayoutTreeWindowController: NSObject, NSWindowDelegate {
    static let shared = LayoutTreeWindowController()

    private var window: NSWindow?
    private let model = LayoutTreeModel()

    func show() {
        if window == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 320, height: 480),
                styleMask: [.titled, .closable, .resizable, .utilityWindow],
                backing: .buffered,
                defer: false
            )
            panel.title = "Layout Tree"
            panel.isReleasedWhenClosed = false
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.delegate = self
            panel.contentView = NSHostingView(rootView: LayoutTreeView(model: model))
            panel.center()
            window = panel
            // Join spatial (leader-key) navigation like a regular window.
            LeaderKeyManager.shared.registerAuxiliaryWindow(panel)
        }
        // Force the window to Deepscape's preferred light/dark style (like the About
        // window), instead of following the OS appearance. Re-applied on each show so a
        // theme change picks up next time it's opened.
        let isLight = AppSettings.shared.style.stringValue == "light"
        window?.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
        model.rebuild()
        window?.makeKeyAndOrderFront(nil)
    }
}
