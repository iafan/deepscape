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

// MARK: - Model

/// Observable snapshot driving `LayoutTreeView`. Subscribes to `SessionManager.didChange`
/// and rebuilds (debounced, so bursts coalesce and reads land after the mutation).
@MainActor
final class LayoutTreeModel: ObservableObject {
    @Published private(set) var roots: [OutlineNode] = []
    /// Ids of rows the user has collapsed. Everything is expanded by default (an empty
    /// set), and a collapse survives the live rebuilds since ids are stable.
    @Published var collapsed: Set<String> = []
    private var cancellable: AnyCancellable?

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
        let focusController = controllers.first { $0.window?.isKeyWindow == true }
            ?? WindowController.frontToBack.first
        let focusedTabID = focusController?.activeGroup.selectedTabID

        roots = controllers.map { controller in
            OutlineNode(
                id: ObjectIdentifier(controller).debugDescription,
                label: controller.window?.title ?? "Window",
                icon: .symbol("macwindow"),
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
                             focusedTabID: UUID?) -> OutlineNode {
        switch pane {
        case .surface(let surface):
            return OutlineNode(id: surface.id.uuidString, label: appName(surface.app), icon: icon(surface.app),
                               detail: surface.browserURL?.absoluteString)

        case .split(let split):
            return .split(
                id: split.id.uuidString, orientation: split.orientation,
                children: split.children.map { node($0, in: controller, focusedTabID: focusedTabID) },
                menu: { [weak controller, weak split] in
                    guard let controller, let split else { return nil }
                    return controller.splitMenu(for: split)
                }
            )

        case .group(let group):
            return .group(
                id: group.id.uuidString, isToolbarHidden: group.toolbarHidden,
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
                                focusedTabID: UUID?) -> OutlineNode {
        // The single focused surface's tab is accented.
        let focused = tab.id == focusedTabID
        return .tab(
            id: tab.id.uuidString, label: tab.title, detail: focused ? "focused" : nil, accented: focused,
            children: tab.surface == nil ? [node(tab.pane, in: controller, focusedTabID: focusedTabID)] : [],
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

    /// Bring `controller`'s window to front and activate `group`'s pane, revealing it by
    /// selecting every ancestor tab on the path (so a nested pane isn't left hidden behind
    /// unselected parents); when `selectTab` is given, selects it too.
    private static func focus(_ group: TabGroup, selectTab: UUID?, in controller: WindowController) {
        controller.revealGroup(group, selectTab: selectTab)
    }

    private static func icon(_ app: TabApp) -> OutlineNode.Icon {
        switch app {
        case .new: return .symbol("plus.square")
        case .browser: return .symbol("globe")
        case .terminal: return .symbol("terminal")
        case .plugin: return .app
        case .detachedPlaceholder: return .symbol("rectangle.on.rectangle.slash")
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

    // Deepscape theme colors (not the OS system colors), so the window matches the preferred
    // light/dark style from settings like every other Deepscape window.
    private var theme: ThemeContext { AppSettings.shared.globalTheme }

    var body: some View {
        Group {
            if model.roots.isEmpty {
                ContentUnavailableView("No Windows", systemImage: "macwindow",
                                       description: Text("Open a window to see its layout."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                OutlineTree(nodes: model.roots, collapsed: $model.collapsed,
                            colors: .init(text: theme.fg, secondary: theme.fg.opacity(0.5),
                                          accent: theme.color("colors.selectionBg")))
            }
        }
        .background(theme.bg)
        .frame(minWidth: 260, minHeight: 200)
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
        window?.appearance = AppSettings.shared.globalTheme.appearance
        model.rebuild()
        window?.makeKeyAndOrderFront(nil)
    }
}
