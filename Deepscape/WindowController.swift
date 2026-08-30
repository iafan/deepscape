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
    /// The split config last built into `rootPane`, to skip rebuilds on unrelated edits.
    private var appliedSplit: PaneConfig.SplitConfig?
    /// Forwards each live group's changes to this controller so SwiftUI `onChange`
    /// observers of the computed `tabs` / `selectedTabID` proxies still fire.
    private var groupObservers: [AnyCancellable] = []

    /// The currently active pane group (falls back to the first group, then rootGroup).
    var activeGroup: TabGroup {
        rootPane.allGroups.first { $0.id == activeGroupID }
            ?? rootPane.allGroups.first ?? rootGroup
    }

    /// Every tab across all panes (not just the active group).
    var allTabs: [Tab] { rootPane.allGroups.flatMap { $0.tabs } }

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

    /// Make `group` the active pane and focus its selected tab's surface. Used by
    /// keyboard navigation so panes behave like windows.
    func activatePane(_ group: TabGroup) {
        activeGroupID = group.id
        if let tabID = group.selectedTabID {
            tabViewStore?.focusView(for: tabID)
        }
    }

    // MARK: - Interactive split / close

    /// Split the active pane. See `splitPane(_:orientation:)`.
    func splitActivePane(_ orientation: PaneOrientation) {
        splitPane(activeGroup, orientation: orientation)
    }

    /// Close the active pane. See `closePane(_:)`.
    func closeActivePane() {
        closePane(activeGroup)
    }

    /// Split `group` along `orientation`, inserting a new blank pane beside it and
    /// focusing the new pane (which shows the Browser/Terminal chooser).
    func splitPane(_ group: TabGroup, orientation: PaneOrientation) {
        let active = group
        let newGroup = TabGroup(
            tabs: [Tab(title: "New Tab", surface: Surface(app: .new))],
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
        appliedSplit = nil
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
        // Child A adopts the tab's current surface, moved live so nothing reloads.
        let leafTab = Tab(title: tab.title, surface: surface)
        tabViewStore?.transferView(from: tab.id, to: leafTab.id)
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
        appliedSplit = nil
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
        // tombstones the ids so the closing pane rendering one last time during the
        // collapse can't resurrect the just-destroyed terminal/webview.
        for tab in active.tabs { tabViewStore?.closeView(for: tab.id) }

        // Remove this pane's slot, then collapse the split if only one child remains,
        // so splitting and then closing returns the tree to its original shape (no
        // degenerate one-child splits left behind).
        parent.removeChild(at: index)
        collapseIfDegenerate(parent)

        activeGroupID = (neighborGroup ?? rootPane.allGroups.first ?? rootGroup).id
        observeGroups()
        rootPaneToken = UUID()
        appliedSplit = nil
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
    /// keeps the same `TabGroup` instance (and its tab surfaces, keyed by tab id in the
    /// store); it only moves to a new spot in the tree, so its hosting view is rebuilt
    /// and its surface reparented — `TabContentContainer` re-asserts ownership of the
    /// shared surface after the transaction so it isn't orphaned in the old container.
    private func collapseIfDegenerate(_ split: SplitNode) {
        guard split.children.count == 1 else { return }
        let survivor = split.children[0]

        // An in-tab split (the split is a tab's own `pane`, not a child of another
        // split): fold it back into the owning tab. If the survivor is a group with a
        // single surface tab, the tab becomes a plain surface again (moving the live
        // surface back onto the tab's id); otherwise the tab hosts the survivor directly.
        if let (group, tabIndex) = findTabOwning(splitID: split.id, in: rootPane) {
            if case .group(let g) = survivor, g.tabs.count == 1,
               case .surface = g.tabs[0].pane {
                let leaf = g.tabs[0]
                tabViewStore?.transferView(from: leaf.id, to: group.tabs[tabIndex].id)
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
    var accentedTabIndex: Int? {
        get { activeGroup.accentedIndex }
        set { activeGroup.accentedIndex = newValue }
    }
    @Published var pluginReloadToken = UUID()
    @Published var reloadToken = UUID()
    @Published var findCommand: FindCommand?
    @Published var zoomCommand: ZoomCommand?
    // The window's toolbar chrome. The single (non-split) pane renders through the same
    // `PaneView` as split panes, which reads its `TabGroup`'s chrome, so mirror these
    // window-level values into `rootGroup`. (Config, the native titlebar setup, and the
    // traffic-light coupling all still drive these window-level properties.)
    @Published var toolbarHidden = false {
        didSet { rootGroup.toolbarHidden = toolbarHidden }
    }
    @Published var toolbarStyle: ToolbarStyle = .large {
        didSet { rootGroup.toolbarStyle = toolbarStyle }
    }
    @Published var toolbarWidth: CGFloat = TabGroup.defaultToolbarWidth {
        didSet { rootGroup.toolbarWidth = toolbarWidth }
    }
    @Published var toolbarPosition: ToolbarPosition = .top {
        didSet { rootGroup.toolbarPosition = toolbarPosition }
    }
    @Published var isWindowFocused = false
    /// Whether the window is in macOS full-screen. Drives the black-cornered rounding
    /// of the whole window surface when `roundedPaneCorners` is enabled.
    @Published var isFullScreen = false
    var isFindBarVisible = false
    var alwaysOnTop = false
    var focusable = true
    var trafficLightsHidden = false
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
    lazy var urlInputPanel = URLInputPanel()

    override init() {
        rootPane = .group(rootGroup)
        activeGroupID = rootGroup.id
        super.init()
        toolbarStyle = ToolbarStyle(rawValue: AppSettings.shared.toolbarStyle.stringValue) ?? .large
        Self.registry.add(self)
        observeGroups()
    }

    /// Forward every live group's changes to this controller so SwiftUI observers
    /// of the computed `tabs` / `selectedTabID` proxies keep firing. Re-run whenever
    /// `rootPane` is rebuilt.
    private func observeGroups() {
        groupObservers = rootPane.allGroups.map { group in
            group.objectWillChange.sink { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }

    func applyToolbarStyle() {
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
        applyToolbarStyle()

        let becomeKey = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self] _ in self?.isWindowFocused = true }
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

    /// Compute an effective config key for each tab config.
    /// Uses `id` when unique, falls back to content-hash disambiguation for duplicates.
    private static func computeConfigKeys(for configs: [WindowConfig.TabConfig]) -> [String] {
        var usedKeys = Set<String>()
        var keys: [String] = []

        for cfg in configs {
            let baseId = cfg.id ?? ""
            let key: String
            if !usedKeys.contains(baseId) {
                key = baseId
            } else {
                // Duplicate base id — disambiguate with content hash
                let contentString: String
                if let url = cfg.url {
                    contentString = url.absoluteString
                } else {
                    contentString = cfg.command ?? ""
                }
                let candidate = baseId + "." + FolderRegistry.computeID(contentString)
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

    /// Reconcile the stable root group's tabs against config (non-split window).
    private func applyTabsDiff(_ tabConfigs: [WindowConfig.TabConfig]) {
        DispatchQueue.main.async {
            self.reconcileTabs(in: self.rootGroup, with: tabConfigs)
            self.rootPaneToken = UUID()
        }
    }

    /// Key-based diffing: match a group's existing tabs to new configs by config key,
    /// reusing tab identities (and their live surfaces) where possible. Unmatched
    /// configs get fresh UUIDs; removed tabs drop out. Assigns the result to `group`.
    private func reconcileTabs(in group: TabGroup, with tabConfigs: [WindowConfig.TabConfig]) {
        let oldTabs = group.tabs
        let newKeys = Self.computeConfigKeys(for: tabConfigs)

        // Build lookup from configKey → old tab
        var oldByKey: [String: Tab] = [:]
        for tab in oldTabs where !tab.configKey.isEmpty {
            oldByKey[tab.configKey] = tab
        }

        var matchedOldIDs = Set<UUID>()
        // Result array: index → Tab (built up across phases)
        var result = [Tab?](repeating: nil, count: tabConfigs.count)

        // Phase 1 — Key match
        for (i, key) in newKeys.enumerated() {
            if !key.isEmpty, let oldTab = oldByKey[key], !matchedOldIDs.contains(oldTab.id) {
                result[i] = Tab(id: oldTab.id, from: tabConfigs[i], configKey: key)
                matchedOldIDs.insert(oldTab.id)
            }
        }

        // Phase 2 — Create: remaining unmatched new configs get fresh UUIDs
        var created = 0
        for i in 0..<tabConfigs.count where result[i] == nil {
            result[i] = Tab(from: tabConfigs[i], configKey: newKeys[i])
            created += 1
        }

        let newTabs = result.compactMap { $0 }
        let reused = newTabs.count - created
        debugLog("WindowController: reconcileTabs reused=\(reused) created=\(created) removed=\(oldTabs.count - reused)")

        // Preserve selection if it still exists
        let newSelectedID: UUID?
        if let current = group.selectedTabID, newTabs.contains(where: { $0.id == current }) {
            newSelectedID = current
        } else {
            newSelectedID = newTabs.first?.id
        }

        group.tabs = newTabs
        group.selectedTabID = newSelectedID
    }

    /// True when the content is the stable non-split root group.
    var rootIsStableGroup: Bool {
        if case .group(let g) = rootPane, g === rootGroup { return true }
        return false
    }

    /// Build (or tear down) the split pane tree from config. Rebuilds only when the
    /// split config actually changed, so unrelated edits (e.g. window frame) don't
    /// destroy live pane surfaces. Divider ratios are ephemeral and not reconciled.
    private func applySplit(_ config: WindowConfig) {
        guard let split = config.split else {
            // Non-split: the stable root group is the content.
            if !rootIsStableGroup {
                appliedSplit = nil
                rootPane = .group(rootGroup)
                activeGroupID = rootGroup.id
                observeGroups()
                rootPaneToken = UUID()
            }
            return
        }
        if appliedSplit == split { return }

        // If the new split has the same structure (orientations + pane counts) as the
        // current tree, reconcile tabs in place so unaffected panes keep their live
        // surfaces (terminal scrollback etc.). Only a structural change rebuilds.
        if Self.structureMatches(rootPane, .split(split)) {
            appliedSplit = split
            reconcilePane(rootPane, .split(split))
            rootPaneToken = UUID()
            debugLog("WindowController: reconciled split in place (\(rootPane.allGroups.count) pane(s))")
            return
        }

        appliedSplit = split
        rootPane = PaneBuilder.build(
            .split(split),
            defaultToolbarHidden: config.toolbarHidden ?? false,
            defaultToolbarStyle: config.toolbarStyle ?? toolbarStyle,
            defaultToolbarPosition: config.toolbarPosition ?? toolbarPosition,
            defaultToolbarWidth: config.toolbarWidth.map { CGFloat($0) } ?? toolbarWidth
        )
        activeGroupID = rootPane.allGroups.first?.id ?? rootGroup.id
        observeGroups()
        rootPaneToken = UUID()
        debugLog("WindowController: built split pane tree with \(rootPane.allGroups.count) pane(s)")
    }

    /// Whether a live pane tree has the same shape (split orientations + pane counts,
    /// recursively) as a parsed config — i.e. it can be reconciled in place.
    private static func structureMatches(_ node: PaneNode, _ config: PaneConfig) -> Bool {
        switch (node, config) {
        case (.group, .tabGroup):
            return true
        case let (.split(s), .split(c)):
            return s.orientation == c.orientation
                && s.children.count == c.panes.count
                && zip(s.children, c.panes).allSatisfy { structureMatches($0, $1) }
        default:
            return false
        }
    }

    /// Reconcile a structurally-matching tree in place: update each group's tabs,
    /// preserving pane identities and their surfaces. Ratios are left untouched
    /// (ephemeral). Assumes `structureMatches` already returned true.
    private func reconcilePane(_ node: PaneNode, _ config: PaneConfig) {
        switch (node, config) {
        case let (.group(group), .tabGroup(cfg)):
            reconcileTabs(in: group, with: cfg.tabs)
        case let (.split(splitNode), .split(cfg)):
            for (child, childCfg) in zip(splitNode.children, cfg.panes) {
                reconcilePane(child, childCfg)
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
        applySplit(config)
        if rootIsStableGroup {
            applyTabsDiff(config.tabs ?? [])
        }
        if let value = config.alwaysOnTop, value != alwaysOnTop {
            alwaysOnTop = value
            window?.level = value ? .floating : .normal
        }
        if let value = config.toolbarStyle, value != toolbarStyle {
            toolbarStyle = value
            applyToolbarStyle()
        }
        if let value = config.toolbarPosition, value != toolbarPosition {
            toolbarPosition = value
        }
        if let value = config.toolbarWidth.map({ CGFloat($0) }), value != toolbarWidth {
            toolbarWidth = value
        }
        if let value = config.toolbarHidden, value != toolbarHidden {
            // Toggle toolbar state without frame preservation; the correct
            // frame will be applied below via applyWindowFrame.
            toolbarHidden.toggle()
            if toolbarHidden {
                window?.toolbar?.isVisible = false
                window?.titlebarAppearsTransparent = true
                window?.styleMask.insert(.fullSizeContentView)
            } else {
                applyToolbarStyle()
            }
        }
        let effectiveTrafficLightsHidden: Bool? = config.trafficLightsHidden
            ?? ((!AppSettings.shared.controlTrafficLightsSeparately.boolValue && config.toolbarHidden != nil) ? config.toolbarHidden : nil)
        if let value = effectiveTrafficLightsHidden {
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
