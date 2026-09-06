//
//  WindowController.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import Combine
import SwiftUI

struct FindCommand: Equatable {
    enum Kind { case show, next, previous, useSelection, dismiss }
    let kind: Kind
    let id = UUID()
}

struct ZoomCommand: Equatable {
    enum Kind { case zoomIn, zoomOut, reset }
    let kind: Kind
    let id = UUID()
}

class WindowController: NSObject, NSMenuDelegate, ObservableObject {
    private static let registry = NSHashTable<WindowController>.weakObjects()
    static var allControllers: [WindowController] { registry.allObjects }

    /// The window content is always a pane tree. A plain (non-split) window is a
    /// single `.group(rootGroup)`; a split window is a deeper tree. See
    /// docs/internal/split-views-plan.md.
    @Published var rootPane: PaneNode
    /// The pane the window-level commands (add/close/find/zoom/reload) act on.
    @Published var activeGroupID: UUID
    /// Bumped whenever `rootPane` is rebuilt, so views can refresh surface bookkeeping.
    @Published var rootPaneToken = UUID()
    /// Stable group backing a non-split window, so config reloads reconcile tabs in
    /// place (preserving terminal scrollback / scroll position) instead of rebuilding.
    let rootGroup = TabGroup(tabs: [])
    /// The root config last built into `rootPane`, to skip rebuilds on unrelated edits.
    private var appliedRoot: PaneConfig?
    /// Forwards each live group's changes to this controller so SwiftUI `onChange`
    /// observers of the computed `tabs` / `selectedTabID` proxies still fire.
    private var groupObservers: [AnyCancellable] = []

    /// Stable logical identity for app-wide layout undo/redo. Unlike the NSWindow or this
    /// controller (both destroyed on close), this id lets a snapshot match — and, when the
    /// window was closed, recreate — the same logical window across undo/redo. Assigned once;
    /// `WindowManager` overrides it when recreating a window from a snapshot.
    var windowID = UUID()

    /// Delegate that highlights the area a context-menu item refers to while the item
    /// is hovered. Retained here because `NSMenu.delegate` is weak.
    /// See `WindowController+MenuHoverHighlight`.
    lazy var menuHoverHighlightDelegate = MenuHoverHighlightDelegate(controller: self)

    /// The currently active pane group (falls back to the first group, then rootGroup).
    var activeGroup: TabGroup {
        rootPane.allGroups.first { $0.id == activeGroupID }
            ?? rootPane.allGroups.first ?? rootGroup
    }

    /// Every tab across all panes (not just the active group).
    var allTabs: [Tab] { rootPane.allGroups.flatMap { $0.tabs } }

    /// Whether this window is in its blank default state — a single group holding one
    /// "new" chooser tab. Such windows aren't worth persisting to the session.
    var isEmptyDefault: Bool {
        guard case .group(let group) = rootPane, group.tabs.count == 1,
              case .surface(let surface)? = group.tabs.first?.pane else { return false }
        return surface.app == .new
    }

    /// The groups currently rendered as content leaves — descending only through each
    /// group's *selected* tab, and stopping at a group whose selected tab shows a
    /// surface. Excludes container groups (whose selected tab is a nested split) and
    /// nested groups belonging to unselected tabs. This is the set that keyboard pane
    /// navigation treats as windows.
    var visibleLeafGroups: [TabGroup] { Self.visibleLeafGroups(in: rootPane) }

    private static func visibleLeafGroups(in node: PaneNode) -> [TabGroup] {
        switch node {
        case .surface:
            return []
        case .split(let split):
            return split.children.flatMap { visibleLeafGroups(in: $0) }
        case .group(let group):
            guard let selected = group.selectedTab else { return [group] }
            switch selected.pane {
            case .surface:
                return [group]
            case .split, .group:
                return visibleLeafGroups(in: selected.pane)
            }
        }
    }

    /// The currently rendered container groups — those whose selected tab hosts a nested
    /// split/group rather than a surface. Their content area belongs to descendant leaves,
    /// but their own chrome (the tab bar) is theirs. Outermost first, so `last(where:)`
    /// over a click point yields the innermost container whose chrome was hit.
    var visibleContainerGroups: [TabGroup] { Self.visibleContainerGroups(in: rootPane) }

    private static func visibleContainerGroups(in node: PaneNode) -> [TabGroup] {
        switch node {
        case .surface:
            return []
        case .split(let split):
            return split.children.flatMap { visibleContainerGroups(in: $0) }
        case .group(let group):
            guard let selected = group.selectedTab else { return [] }
            switch selected.pane {
            case .surface:
                return []
            case .split, .group:
                return [group] + visibleContainerGroups(in: selected.pane)
            }
        }
    }

    /// Make the active pane's selected surface the window's first responder, so keyboard
    /// focus follows the highlighted pane. Safe to call when views aren't ready yet
    /// (`focusView` no-ops until the view exists).
    func focusActivePaneSurface() {
        tabViewStore?.focusView(for: activeGroup.selectedTab?.surfaceID)
    }

    /// Make `group` the active pane and focus its selected tab's surface. Used by
    /// keyboard navigation so panes behave like windows.
    func activatePane(_ group: TabGroup) {
        activeGroupID = group.id
        tabViewStore?.focusView(for: group.selectedTab?.surfaceID)
    }

    // MARK: - Interactive split / close

    /// Split the active pane. See `splitPane(_:orientation:)`.
    func splitActivePane(_ orientation: PaneOrientation) {
        splitPane(activeGroup, orientation: orientation)
    }

    /// Split the active pane's selected tab's content into a nested layout. See
    /// `splitTab(id:in:orientation:)`. No-op unless the selected tab is a single surface.
    func splitActiveTab(_ orientation: PaneOrientation) {
        let group = activeGroup
        guard let tabID = group.selectedTabID else { return }
        splitTab(id: tabID, in: group, orientation: orientation)
    }

    /// Close the active pane. See `closePane(_:)`.
    func closeActivePane() {
        closePane(activeGroup)
    }

    /// Install a single live `tab` as this (freshly created) window's entire content,
    /// reusing the stable `rootGroup`. Used when detaching a tab into its own window: the
    /// tab keeps its surface id, so the shared `SurfaceRegistry` reuses its live view — the
    /// surface simply reparents into this window on the next render, with no reload. Runs
    /// synchronously (no async reconcile) so the new window references the surface before
    /// the source window drops it, keeping the global-union GC from reaping it in between.
    /// A label for this window as a section header in the "Move to ▸" menu — the window
    /// title, falling back to the active pane's selected tab title.
    var windowMenuLabel: String {
        if let title = window?.title, !title.isEmpty { return title }
        return activeGroup.selectedTab?.title ?? "Window"
    }

    /// Receive a live `tab` moved in from another (or the same) window, appending it to
    /// `group` and selecting it. The tab keeps its surface id, so the shared
    /// `SurfaceRegistry` reuses its live view — it reparents into this window, no reload.
    /// `index` inserts at that slot (clamped); `nil` appends. Drag-and-drop passes a drop
    /// index; the menu-driven move appends.
    /// `select` carries the dragged tab's source active-state: an active tab keeps focus
    /// (selects it here and activates this group), an inactive tab lands quietly, leaving the
    /// destination's current selection and active pane untouched. Still selects if the
    /// destination had no selection, so a group is never left without one.
    func receiveTab(_ tab: Tab, into group: TabGroup, at index: Int? = nil, select: Bool = true) {
        let i = min(max(0, index ?? group.tabs.count), group.tabs.count)
        debugLog("receiveTab: [\(tab.title)] surfaceID=\(tab.surfaceID?.uuidString.prefix(4) ?? "nil") into group \(ObjectIdentifier(group).hashValue & 0xffff) at \(i) select=\(select)")
        group.tabs.insert(tab, at: i)
        if select || group.selectedTabID == nil {
            group.selectedTabID = tab.id
            activeGroupID = group.id
        }
    }

    func adoptSingleTab(_ tab: Tab) {
        debugLog("adoptSingleTab: [\(tab.title)] surfaceID=\(tab.surfaceID?.uuidString.prefix(4) ?? "nil") into new window's rootGroup \(ObjectIdentifier(rootGroup).hashValue & 0xffff)")
        rootGroup.tabs = [tab]
        rootGroup.selectedTabID = tab.id
        rootPane = .group(rootGroup)
        activeGroupID = rootGroup.id
        appliedRoot = nil
        observeGroups()
        rootPaneToken = UUID()
    }

    /// Split `group` along `orientation`, inserting a new blank pane beside it and
    /// focusing the new pane (which shows the Browser/Terminal chooser).
    func splitPane(_ group: TabGroup, orientation: PaneOrientation) {
        let active = group
        let newGroup = TabGroup(
            tabs: [Tab.newTab()],
            toolbarHidden: active.toolbarHidden,
            toolbarStyle: active.toolbarStyle
        )

        if let (parent, index) = findParentSplit(of: active, in: rootPane) {
            if parent.orientation == orientation {
                // Same orientation → add a sibling (natural tiling, no nesting).
                parent.insertChild(.group(newGroup), after: index)
            } else {
                // Different orientation → nest a new split in this slot.
                parent.children[index] = .split(SplitNode(
                    orientation: orientation,
                    children: [.group(active), .group(newGroup)],
                    ratios: nil
                ))
            }
        } else {
            // Active pane is the whole window content → wrap it in a split.
            rootPane = .split(SplitNode(
                orientation: orientation,
                children: [.group(active), .group(newGroup)],
                ratios: nil
            ))
        }

        activeGroupID = newGroup.id
        observeGroups()
        rootPaneToken = UUID()
        // Interactive layout changes aren't reflected back into the JSON split config.
        appliedRoot = nil
        debugLog("WindowController: split active pane \(orientation)")
    }

    /// Split a *tab's content* (not the pane): subdivide the tab identified by `tabID`
    /// into a nested pane tree that lives inside that one tab. The tab's current surface
    /// moves (live, no reload) into the first sub-pane; a blank pane is added beside it
    /// and focused. Only meaningful for a surface tab; a subdivided tab is split further
    /// via its sub-panes' own pane menus.
    func splitTab(id tabID: UUID, in group: TabGroup, orientation: PaneOrientation) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }),
              case .surface(let surface) = group.tabs[index].pane else { return }
        let tab = group.tabs[index]

        // Child panes start in the default chrome state (top tab bar, default size,
        // visible) rather than inheriting the parent tab's toolbar settings.
        // Child A adopts the tab's current surface, moved live so nothing reloads: the
        // surface value (and its stable id) moves into the leaf tab, and the store keys
        // the live view by that surface id, so no view transfer is needed.
        let leafTab = Tab(title: tab.title, surface: surface)
        let childA = TabGroup(tabs: [leafTab])
        // Child B is a fresh blank pane (Browser/Terminal chooser).
        let childB = TabGroup(tabs: [Tab(title: "New Tab", surface: Surface(app: .new))])

        group.tabs[index].pane = .split(SplitNode(
            orientation: orientation,
            children: [.group(childA), .group(childB)],
            ratios: nil
        ))

        activeGroupID = childB.id
        observeGroups()
        rootPaneToken = UUID()
        appliedRoot = nil
        debugLog("WindowController: split tab \(tab.title) \(orientation)")
    }

    /// Close `group`, giving its space to its neighbors and focusing one of them.
    /// No-op when the window has only a single pane.
    func closePane(_ group: TabGroup) {
        let active = group
        guard rootPane.allGroups.count > 1,
              let (parent, index) = findParentSplit(of: active, in: rootPane) else { return }

        // Choose a neighbor to focus after removal.
        let neighborIndex = index > 0 ? index - 1 : 1
        let neighborGroup = parent.children.indices.contains(neighborIndex)
            ? firstGroup(in: parent.children[neighborIndex]) : nil

        // Destroy the closed pane's surfaces for good. `closeView` (not `removeView`)
        // tombstones the surface ids so the closing pane rendering one last time during
        // the collapse can't resurrect the just-destroyed terminal/webview.
        for tab in active.tabs { SurfaceRegistry.shared.closeView(for: tab.surfaceID) }

        // Remove this pane's slot, then collapse the split if only one child remains,
        // so splitting and then closing returns the tree to its original shape (no
        // degenerate one-child splits left behind).
        parent.removeChild(at: index)
        collapseIfDegenerate(parent)

        activeGroupID = (neighborGroup ?? rootPane.allGroups.first ?? rootGroup).id
        observeGroups()
        rootPaneToken = UUID()
        appliedRoot = nil
        activatePane(activeGroup)
        debugLog("WindowController: closed active pane")
    }

    // MARK: - Pane-tree helpers

    /// The split node that directly contains `group`, and the child index, if any.
    /// Descends into each tab's own `pane`, so groups nested inside an in-tab split
    /// are found too.
    private func findParentSplit(of group: TabGroup, in node: PaneNode) -> (SplitNode, Int)? {
        switch node {
        case .surface:
            return nil
        case .group(let g):
            for tab in g.tabs {
                if let found = findParentSplit(of: group, in: tab.pane) { return found }
            }
            return nil
        case .split(let s):
            for (i, child) in s.children.enumerated() {
                if case .group(let g) = child, g === group { return (s, i) }
                if let found = findParentSplit(of: group, in: child) { return found }
            }
            return nil
        }
    }

    /// First leaf group found in a subtree (depth-first).
    private func firstGroup(in node: PaneNode) -> TabGroup? {
        node.allGroups.first
    }

    /// The split node that directly contains the node with `id`, and its child index.
    /// Descends into tab panes as well as split children.
    private func findParentSplit(ofNode id: UUID, in node: PaneNode) -> (SplitNode, Int)? {
        switch node {
        case .surface:
            return nil
        case .group(let g):
            for tab in g.tabs {
                if let found = findParentSplit(ofNode: id, in: tab.pane) { return found }
            }
            return nil
        case .split(let s):
            for (i, child) in s.children.enumerated() {
                if child.id == id { return (s, i) }
                if let found = findParentSplit(ofNode: id, in: child) { return found }
            }
            return nil
        }
    }

    /// The tab (its group + index) whose own `pane` is the split with `splitID`. Used
    /// to collapse an in-tab split back into the owning tab when it drops to one child.
    private func findTabOwning(splitID: UUID, in node: PaneNode) -> (TabGroup, Int)? {
        switch node {
        case .surface:
            return nil
        case .group(let g):
            for (i, tab) in g.tabs.enumerated() {
                if case .split(let s) = tab.pane, s.id == splitID { return (g, i) }
                if let found = findTabOwning(splitID: splitID, in: tab.pane) { return found }
            }
            return nil
        case .split(let s):
            for child in s.children {
                if let found = findTabOwning(splitID: splitID, in: child) { return found }
            }
            return nil
        }
    }

    /// Collapse a split that has been reduced to a single child into that child, so
    /// the tree returns to the shape it had before the split was created. The survivor
    /// keeps the same `TabGroup` instance (and its tab surfaces, keyed by surface id in
    /// the store); it only moves to a new spot in the tree, so its hosting view is rebuilt
    /// and its surface reparented — `TabContentContainer` re-asserts ownership of the
    /// shared surface after the transaction so it isn't orphaned in the old container.
    private func collapseIfDegenerate(_ split: SplitNode) {
        guard split.children.count == 1 else { return }
        let survivor = split.children[0]

        // An in-tab split (the split is a tab's own `pane`, not a child of another
        // split): fold it back into the owning tab. If the survivor is a group with a
        // single surface tab, the tab becomes a plain surface again (the live surface
        // moves back onto the tab via its pane); otherwise the tab hosts the survivor.
        if let (group, tabIndex) = findTabOwning(splitID: split.id, in: rootPane) {
            if case .group(let g) = survivor, g.tabs.count == 1,
               case .surface = g.tabs[0].pane {
                let leaf = g.tabs[0]
                // The surface (with its stable id) moves back onto the owning tab via its
                // pane; the store keys the live view by surface id, so no transfer needed.
                group.tabs[tabIndex].pane = leaf.pane
            } else {
                group.tabs[tabIndex].pane = survivor
            }
            return
        }

        guard let (grandparent, idx) = findParentSplit(ofNode: split.id, in: rootPane) else {
            // `split` is the root. Collapsing to a bare group returns the window to a
            // normal single-pane window. `normalContent` always renders the stable
            // `rootGroup`, so fold the survivor's tabs into it rather than swapping in a
            // different group instance (surfaces are keyed by tab id, so they survive).
            if case .group(let g) = survivor, g !== rootGroup {
                rootGroup.tabs = g.tabs
                rootGroup.selectedTabID = g.selectedTabID
                rootGroup.toolbarHidden = g.toolbarHidden
                rootGroup.toolbarStyle = g.toolbarStyle
                rootGroup.toolbarPosition = g.toolbarPosition
                rootGroup.toolbarWidth = g.toolbarWidth
                rootPane = .group(rootGroup)
            } else {
                rootPane = survivor
            }
            return
        }
        // Non-root: replace the degenerate split's slot in its parent with the survivor.
        // The parent's child count is unchanged, so no further collapse can cascade.
        grandparent.children[idx] = survivor
    }

    // Proxies to the active group so existing call sites keep working unchanged.
    var tabs: [Tab] {
        get { activeGroup.tabs }
        set { activeGroup.tabs = newValue }
    }
    var selectedTabID: UUID? {
        get { activeGroup.selectedTabID }
        set { activeGroup.selectedTabID = newValue }
    }
    /// Surface id of the active pane's selected tab (nil for a subdivided tab). The key
    /// under which that tab's live view lives in the store.
    var selectedSurfaceID: UUID? { activeGroup.selectedTab?.surfaceID }

    /// The tab (across all panes) that currently owns the surface with `surfaceID`, if
    /// any. Bridges store callbacks — which speak surface ids — back to the tab-id-keyed
    /// find bar and notification routing. A surface belongs to exactly one tab at a time.
    func tabID(forSurface surfaceID: UUID) -> UUID? {
        allTabs.first { $0.surfaceID == surfaceID }?.id
    }
    var accentedTabIndex: Int? {
        get { activeGroup.accentedIndex }
        set { activeGroup.accentedIndex = newValue }
    }
    @Published var pluginReloadToken = UUID()
    @Published var reloadToken = UUID()
    @Published var findCommand: FindCommand?
    @Published var zoomCommand: ZoomCommand?
    @Published var isWindowFocused = false
    /// Whether the window is in macOS full-screen. Drives the black-cornered rounding
    /// of the whole window surface when `roundedPaneCorners` is enabled.
    @Published var isFullScreen = false
    var isFindBarVisible = false
    var alwaysOnTop = false
    var focusable = true
    var trafficLightsHidden = false
    /// Per-window style override forced onto the whole pane tree: `"light"`/`"dark"` theme
    /// everything inside (until a tab redefines its own style), `nil` (or `"inherit"`)
    /// defers to the global style and each content type's own default. Sits above tabs in
    /// the inheritance chain: config → window → tab → nested tab.
    @Published var styleOverride: String?
    /// Per-window personalization (solid/gradient/image) behind top-level toolbars.
    /// `nil` = none (the default). Setting it refreshes the cached image.
    @Published var personalization: Personalization? {
        didSet { reloadPersonalizationImage() }
    }
    /// The decoded image for an `.image` personalization, cached so panes don't reload it
    /// from disk on every render. `nil` for other kinds or when the file can't be read.
    @Published private(set) var personalizationImage: NSImage?
    /// The path the cached image was loaded from, to avoid redundant disk reads.
    private var personalizationImagePath: String?
    var apps: [String: AppOverride]?
    var isZoomed = false
    private var preZoomFrame: NSRect?
    private var lightboxWindow: NSWindow?
    var configPath: String? {
        didSet { updateWindowTitle() }
    }
    weak var window: NSWindow?
    /// Set by ContentView so pane context-menu actions (reload) can reach surfaces.
    weak var tabViewStore: TabViewStore?

    /// Project directory (parent of `.deepscape/`), derived from the config path.
    var projectDir: String? {
        guard let configPath else { return nil }
        let configDir = (configPath as NSString).deletingLastPathComponent
        return (configDir as NSString).deletingLastPathComponent
    }
    private var focusObservers: [NSObjectProtocol] = []
    var toolbarMenuItems: [String: NSMenuItem] = [:]
    lazy var menu: NSMenu = buildToolbarMenu()
    lazy var tabEditDialog = TabEditDialog()
    lazy var personalizationDialog = PersonalizationDialog()

    /// Load (or clear) the cached personalization image to match the current value,
    /// skipping the disk read when the path hasn't changed.
    private func reloadPersonalizationImage() {
        if case .image(let path)? = personalization?.background {
            guard path != personalizationImagePath else { return }
            personalizationImagePath = path
            personalizationImage = NSImage(contentsOfFile: path)
        } else {
            personalizationImagePath = nil
            personalizationImage = nil
        }
    }

    override init() {
        rootPane = .group(rootGroup)
        activeGroupID = rootGroup.id
        super.init()
        rootGroup.toolbarStyle = ToolbarStyle(rawValue: AppSettings.shared.toolbarStyle.stringValue) ?? .large
        Self.registry.add(self)
        observeGroups()
    }

    /// Clear `appliedRoot` so an interactive layout change (split/close/move/undo/redo)
    /// isn't mistaken for the last config-built scene. Exposed for the layout-history
    /// extension, which can't touch the private stored property directly.
    func markInteractiveLayoutChange() {
        appliedRoot = nil
    }

    /// Forward every live group's changes to this controller so SwiftUI observers
    /// of the computed `tabs` / `selectedTabID` proxies keep firing. Re-run whenever
    /// `rootPane` is rebuilt.
    func observeGroups() {
        groupObservers = rootPane.allGroups.map { group in
            group.objectWillChange.sink { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }

    /// Make the window chromeless — hide the native toolbar and titlebar background so
    /// our SwiftUI content (tab bars, drag strip) fills the whole window. This is a
    /// one-time window setup, independent of any group's toolbar chrome.
    func configureWindowChrome() {
        guard let window else { return }
        window.toolbar?.isVisible = false
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)

        // Remove the NSVisualEffectView that macOS places behind all content in NSThemeFrame,
        // which tints the titlebar region even with titlebarAppearsTransparent.
        if let themeFrame = window.contentView?.superview {
            for subview in themeFrame.subviews where subview is NSVisualEffectView {
                subview.isHidden = true
            }
        }
    }

    func selectPreviousTab() {
        guard tabs.count > 1,
              let index = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }
        let prev = (index - 1 + tabs.count) % tabs.count
        selectedTabID = tabs[prev].id
    }

    func selectNextTab() {
        guard tabs.count > 1,
              let index = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }
        let next = (index + 1) % tabs.count
        selectedTabID = tabs[next].id
    }

    func showToolbarMenu() {
        guard let window, let contentView = window.contentView else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 6, y: 10), in: contentView)
    }

    func showContentContextMenu() {
        guard let window, let contentView = window.contentView else { return }
        let point = NSPoint(x: 6, y: 60)
        guard let event = NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: contentView.convert(point, to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        ) else { return }
        window.sendEvent(event)
    }

    func install(on window: NSWindow) {
        guard self.window == nil else { return }
        self.window = window
        isWindowFocused = window.isKeyWindow
        isFullScreen = window.styleMask.contains(.fullScreen)
        configureWindowChrome()

        let becomeKey = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            self?.isWindowFocused = true
            // Drive keyboard focus from the active pane rather than whatever AppKit's
            // key-view loop picks. Matters on session restore, where the pane tree is
            // built before the window is key, so no pane claims focus and AppKit would
            // otherwise first-respond an arbitrary (e.g. the last) pane.
            self?.focusActivePaneSurface()
        }
        let resignKey = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in self?.isWindowFocused = false }
        let enterFullScreen = NotificationCenter.default.addObserver(
            forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main
        ) { [weak self] _ in self?.isFullScreen = true }
        let exitFullScreen = NotificationCenter.default.addObserver(
            forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main
        ) { [weak self] _ in self?.isFullScreen = false }
        let willClose = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.hideLightbox()
            debugLog("WindowController: clearing tabs on window close")
            for group in self.rootPane.allGroups { group.tabs = [] }
        }
        focusObservers = [becomeKey, resignKey, enterFullScreen, exitFullScreen, willClose]

        updateWindowTitle()
    }

    private func updateWindowTitle() {
        guard let window else { return }
        guard let configPath else {
            window.title = "Deepscape"
            return
        }
        // configPath is like /path/to/project/.deepscape/main.json
        let nsPath = configPath as NSString
        let configName = nsPath.lastPathComponent.replacingOccurrences(of: ".json", with: "")
        let deepscapeDir = nsPath.deletingLastPathComponent
        let projectDir = (deepscapeDir as NSString).lastPathComponent
        if projectDir == ".deepscape" {
            // Parent of .deepscape is the actual project directory
            let projectName = ((deepscapeDir as NSString).deletingLastPathComponent as NSString).lastPathComponent
            window.title = "\(projectName) / \(configName)"
        } else {
            // Config is not inside a .deepscape directory
            window.title = "\(projectDir) / \(configName)"
        }
    }

    func applyWindowFrame(_ config: WindowConfig) {
        guard let frame = config.window, let window else { return }
        let current = window.frame
        let visibleRect = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? current
        let screenW = visibleRect.width
        let screenH = visibleRect.height
        let w = frame.width?.resolve(relativeTo: screenW) ?? current.size.width
        let h = frame.height?.resolve(relativeTo: screenH) ?? current.size.height
        let x = frame.x.map { visibleRect.origin.x + $0.resolve(relativeTo: screenW) } ?? current.origin.x
        let y = frame.y.map { visibleRect.origin.y + screenH - $0.resolve(relativeTo: screenH) - h } ?? current.origin.y
        let inset = CGFloat(AppSettings.shared.windowInset.intValue)
        let newFrame = NSRect(x: x, y: y, width: w, height: h).insetBy(dx: inset, dy: inset)

        // Skip if frame is unchanged (within 1pt tolerance)
        if abs(newFrame.origin.x - current.origin.x) < 1 &&
           abs(newFrame.origin.y - current.origin.y) < 1 &&
           abs(newFrame.width - current.width) < 1 &&
           abs(newFrame.height - current.height) < 1 {
            return
        }

        debugLog("applyWindowFrame: setFrame \(NSStringFromRect(newFrame))")
        window.setFrame(newFrame, display: true)
    }

    /// The toolbar defaults a group inherits when its node doesn't override them.
    /// Chrome is a per-group concern now, so these come from app-wide settings and
    /// fixed defaults — not from the window config.
    struct BuildDefaults {
        var toolbarHidden: Bool
        var toolbarStyle: ToolbarStyle
        var toolbarPosition: ToolbarPosition
        var toolbarWidth: CGFloat
    }

    var buildDefaults: BuildDefaults {
        BuildDefaults(
            toolbarHidden: false,
            toolbarStyle: ToolbarStyle(rawValue: AppSettings.shared.toolbarStyle.stringValue) ?? .large,
            toolbarPosition: .top,
            toolbarWidth: TabGroup.defaultToolbarWidth
        )
    }

    /// Compute an effective config key for each group child (tab).
    /// Uses `id` when unique, falls back to content-hash disambiguation for duplicates.
    private static func computeConfigKeys(for children: [PaneConfig]) -> [String] {
        var usedKeys = Set<String>()
        var keys: [String] = []

        for child in children {
            let baseId = child.nodeID ?? ""
            let key: String
            if !usedKeys.contains(baseId) {
                key = baseId
            } else {
                // Duplicate base id — disambiguate with content hash
                let candidate = baseId + "." + FolderRegistry.computeID(child.contentSignature)
                if !usedKeys.contains(candidate) {
                    key = candidate
                } else {
                    // Hash-suffixed key also collides — append counter
                    var counter = 2
                    while usedKeys.contains(candidate + "." + String(counter)) {
                        counter += 1
                    }
                    key = candidate + "." + String(counter)
                }
                debugLog("WindowController: duplicate config key resolved to \"\(key)\"")
            }
            usedKeys.insert(key)
            keys.append(key)
        }

        return keys
    }

    /// Build a tab from a group child, optionally reusing an existing tab's identity
    /// (and live surface) when the child is a surface, or reconciling its subtree in
    /// place when the child is a structurally-matching container.
    private func makeTab(from child: PaneConfig, configKey: String,
                         reusing oldTab: Tab?, defaults: BuildDefaults) -> Tab {
        let id = oldTab?.id ?? UUID()
        switch child {
        case .surface(let surface):
            return Tab(id: id, from: surface, configKey: configKey)
        case .split, .group:
            if let oldTab, Self.structureMatches(oldTab.pane, child) {
                reconcilePane(oldTab.pane, child, defaults: defaults)
                return Tab(id: id, title: child.title ?? oldTab.title,
                           configKey: configKey, styleOverride: child.style, pane: oldTab.pane)
            }
            let pane = PaneBuilder.build(
                child,
                defaultToolbarHidden: defaults.toolbarHidden,
                defaultToolbarStyle: defaults.toolbarStyle,
                defaultToolbarPosition: defaults.toolbarPosition,
                defaultToolbarWidth: defaults.toolbarWidth
            )
            return Tab(id: id, title: child.title ?? "Group", configKey: configKey,
                       styleOverride: child.style, pane: pane)
        }
    }

    /// Key-based diffing: match a group's existing tabs to new child configs by config
    /// key, reusing tab identities (and their live surfaces / nested panes) where
    /// possible. Unmatched children get fresh UUIDs; removed tabs drop out.
    private func reconcileTabs(in group: TabGroup, with children: [PaneConfig], selected: Int?, defaults: BuildDefaults) {
        let oldTabs = group.tabs
        let newKeys = Self.computeConfigKeys(for: children)

        // Build lookup from configKey → old tab
        var oldByKey: [String: Tab] = [:]
        for tab in oldTabs where !tab.configKey.isEmpty {
            oldByKey[tab.configKey] = tab
        }

        var matchedOldIDs = Set<UUID>()
        // Result array: index → Tab (built up across phases)
        var result = [Tab?](repeating: nil, count: children.count)

        // Phase 1 — Key match
        for (i, key) in newKeys.enumerated() {
            if !key.isEmpty, let oldTab = oldByKey[key], !matchedOldIDs.contains(oldTab.id) {
                result[i] = makeTab(from: children[i], configKey: key, reusing: oldTab, defaults: defaults)
                matchedOldIDs.insert(oldTab.id)
            }
        }

        // Phase 2 — Create: remaining unmatched new children get fresh UUIDs
        var created = 0
        for i in 0..<children.count where result[i] == nil {
            result[i] = makeTab(from: children[i], configKey: newKeys[i], reusing: nil, defaults: defaults)
            created += 1
        }

        var newTabs = result.compactMap { $0 }
        let reused = newTabs.count - created
        debugLog("WindowController: reconcileTabs reused=\(reused) created=\(created) removed=\(oldTabs.count - reused)")

        // A group is never left without tabs: an empty config (or one that removed every
        // tab) falls back to a single New Tab, matching PaneBuilder.build and closeTab.
        if newTabs.isEmpty { newTabs = [Tab.newTab()] }

        // Preserve the live selection across reloads if it still exists; otherwise fall
        // back to the config's `selected` index (initial populate / session restore), then
        // to the first tab.
        let newSelectedID: UUID?
        if let current = group.selectedTabID, newTabs.contains(where: { $0.id == current }) {
            newSelectedID = current
        } else if let selected, newTabs.indices.contains(selected) {
            newSelectedID = newTabs[selected].id
        } else {
            newSelectedID = newTabs.first?.id
        }

        group.tabs = newTabs
        group.selectedTabID = newSelectedID
    }

    /// True when the content is the stable root group (a plain, non-split window).
    var rootIsStableGroup: Bool {
        if case .group(let g) = rootPane, g === rootGroup { return true }
        return false
    }

    /// Build, reconcile, or tear down the node tree from the config's `scene`. Rebuilds
    /// only when the structure actually changed, so unrelated edits (e.g. window frame)
    /// don't destroy live surfaces. Divider ratios are ephemeral and not reconciled.
    private func applyScene(_ config: WindowConfig) {
        let scene = config.sceneNode
        let defaults = buildDefaults

        // A plain group scene reuses the stable rootGroup so tab reconciliation preserves
        // live surfaces (terminal scrollback / scroll position) across config reloads.
        // The root group is just a group: its chrome comes from its own node.
        if case .group(let cfg) = scene {
            if !rootIsStableGroup {
                appliedRoot = nil
                rootPane = .group(rootGroup)
                activeGroupID = rootGroup.id
                observeGroups()
                rootPaneToken = UUID()
            }
            rootGroup.toolbarHidden = cfg.toolbarHidden ?? defaults.toolbarHidden
            rootGroup.toolbarStyle = cfg.toolbarStyle ?? defaults.toolbarStyle
            rootGroup.toolbarPosition = cfg.toolbarPosition ?? defaults.toolbarPosition
            rootGroup.toolbarWidth = cfg.toolbarWidth.map { CGFloat($0) } ?? defaults.toolbarWidth
            DispatchQueue.main.async {
                self.reconcileTabs(in: self.rootGroup, with: cfg.children, selected: cfg.selected, defaults: defaults)
                // Re-subscribe now that the (possibly nested) tree is built: reconcileTabs
                // creates the nested split groups here, after the earlier observeGroups()
                // saw only the bare rootGroup. Without this, edits in a nested group don't
                // reach objectWillChange (no dirty mark / live Layout Tree update).
                self.observeGroups()
                // Restore the active (focused) pane once the (possibly nested) tree is
                // built. Only override when the config actually marks a pane active, so a
                // plain config reload doesn't steal focus from the current pane.
                if let active = Self.activeGroup(in: self.rootPane, config: scene) {
                    self.activeGroupID = active.id
                    self.focusActivePaneSurface()
                }
                self.rootPaneToken = UUID()
            }
            return
        }

        // A split or surface scene.
        if appliedRoot == scene { return }

        // Same structure → reconcile in place so unaffected panes keep live surfaces.
        if Self.structureMatches(rootPane, scene) {
            appliedRoot = scene
            reconcilePane(rootPane, scene, defaults: defaults)
            observeGroups()
            rootPaneToken = UUID()
            debugLog("WindowController: reconciled scene in place (\(rootPane.allGroups.count) pane(s))")
            return
        }

        appliedRoot = scene
        rootPane = PaneBuilder.build(
            scene,
            defaultToolbarHidden: defaults.toolbarHidden,
            defaultToolbarStyle: defaults.toolbarStyle,
            defaultToolbarPosition: defaults.toolbarPosition,
            defaultToolbarWidth: defaults.toolbarWidth
        )
        // Restore the active (focused) pane from the config's `active` marker, falling
        // back to the first pane.
        activeGroupID = Self.activeGroup(in: rootPane, config: scene)?.id
            ?? rootPane.allGroups.first?.id ?? rootGroup.id
        observeGroups()
        rootPaneToken = UUID()
        debugLog("WindowController: built pane tree with \(rootPane.allGroups.count) pane(s)")
    }

    /// Walk a freshly-built live tree alongside the config it was built from (they're
    /// structurally identical) to find the group the config marked `active`. Descends into
    /// each group's tabs so a nested (in-tab) split's active pane is found too.
    private static func activeGroup(in node: PaneNode, config: PaneConfig) -> TabGroup? {
        switch (node, config) {
        case let (.group(group), .group(cfg)):
            if cfg.active == true { return group }
            for (tab, childCfg) in zip(group.tabs, cfg.children) {
                if let found = activeGroup(in: tab.pane, config: childCfg) { return found }
            }
            return nil
        case let (.split(splitNode), .split(cfg)):
            for (child, childCfg) in zip(splitNode.children, cfg.children) {
                if let found = activeGroup(in: child, config: childCfg) { return found }
            }
            return nil
        default:
            return nil
        }
    }

    /// Whether a live pane tree has the same shape (node types, split orientations +
    /// child counts, recursively) as a parsed config — i.e. it can be reconciled in
    /// place. Groups always match groups (their tabs are diffed separately).
    private static func structureMatches(_ node: PaneNode, _ config: PaneConfig) -> Bool {
        switch (node, config) {
        case (.surface, .surface):
            return true
        case (.group, .group):
            return true
        case let (.split(s), .split(c)):
            return s.orientation == c.orientation
                && s.children.count == c.children.count
                && zip(s.children, c.children).allSatisfy { structureMatches($0, $1) }
        default:
            return false
        }
    }

    /// Reconcile a structurally-matching tree in place: update each group's tabs,
    /// preserving pane identities and their surfaces. Ratios are left untouched
    /// (ephemeral). Assumes `structureMatches` already returned true.
    private func reconcilePane(_ node: PaneNode, _ config: PaneConfig, defaults: BuildDefaults) {
        switch (node, config) {
        case let (.group(group), .group(cfg)):
            reconcileTabs(in: group, with: cfg.children, selected: cfg.selected, defaults: defaults)
        case let (.split(splitNode), .split(cfg)):
            for (child, childCfg) in zip(splitNode.children, cfg.children) {
                reconcilePane(child, childCfg, defaults: defaults)
            }
        default:
            break
        }
    }

    private func showLightbox() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let overlay = NSWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        overlay.backgroundColor = .clear
        overlay.isOpaque = false
        overlay.hasShadow = false
        overlay.level = .normal
        overlay.ignoresMouseEvents = false
        overlay.collectionBehavior = [.canJoinAllSpaces, .transient]

        let clickView = LightboxView { [weak self] in
            self?.toggleZoom()
        }
        overlay.contentView = clickView

        overlay.alphaValue = 0
        overlay.orderFront(nil)
        lightboxWindow = overlay

        // Ensure expanded window stays above the lightbox
        window.level = .floating

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.5
            overlay.animator().alphaValue = 1
        }
        debugLog("WindowController: lightbox shown")
    }

    private func hideLightbox() {
        guard let overlay = lightboxWindow else { return }
        lightboxWindow = nil
        window?.level = alwaysOnTop ? .floating : .normal
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            overlay.animator().alphaValue = 0
        }, completionHandler: {
            overlay.orderOut(nil)
        })
        debugLog("WindowController: lightbox hidden")
    }

    func toggleZoom() {
        guard let window else { return }
        let animate = AppSettings.shared.zoomAnimate.boolValue
        if isZoomed, let savedFrame = preZoomFrame {
            isZoomed = false
            preZoomFrame = nil
            hideLightbox()
            if animate {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    window.animator().setFrame(savedFrame, display: true)
                }
            } else {
                window.setFrame(savedFrame, display: true)
            }
            debugLog("WindowController: unzoomed to \(NSStringFromRect(savedFrame))")
        } else {
            let visibleFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
            let pct = CGFloat(AppSettings.shared.zoomSize.intValue) / 100.0
            let w = visibleFrame.width * pct
            let h = visibleFrame.height * pct
            let x = visibleFrame.origin.x + (visibleFrame.width - w) / 2
            let y = visibleFrame.origin.y + (visibleFrame.height - h) / 2
            let expandedFrame = NSRect(x: x, y: y, width: w, height: h)
            preZoomFrame = window.frame
            isZoomed = true
            if AppSettings.shared.zoomLightbox.boolValue {
                showLightbox()
            }
            if animate {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    window.animator().setFrame(expandedFrame, display: true)
                }
            } else {
                window.setFrame(expandedFrame, display: true)
            }
            debugLog("WindowController: zoomed to \(NSStringFromRect(expandedFrame))")
        }
    }

    func apply(_ config: WindowConfig) {
        if isZoomed {
            isZoomed = false
            preZoomFrame = nil
            hideLightbox()
        }
        apps = config.apps
        focusable = config.focusable ?? true
        personalization = config.personalization?.normalized
        styleOverride = config.style
        applyScene(config)
        if let value = config.alwaysOnTop, value != alwaysOnTop {
            alwaysOnTop = value
            window?.level = value ? .floating : .normal
        }
        // Traffic lights are a window property, independent of any group's toolbar.
        if let value = config.trafficLightsHidden {
            trafficLightsHidden = value
            for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                window?.standardWindowButton(buttonType)?.isHidden = value
            }
        }
        applyWindowFrame(config)
    }

    deinit {
        for observer in focusObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

// MARK: - LightboxView

private class LightboxView: NSView {
    var onClick: (() -> Void)?

    convenience init(onClick: @escaping () -> Void) {
        self.init(frame: .zero)
        self.onClick = onClick
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.7).setFill()
        dirtyRect.fill()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}
