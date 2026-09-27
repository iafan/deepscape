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
    /// Cleared by the pane-tree restructuring in `WindowController+PaneTree` (which is why
    /// this is not `private`), so an interactive layout change isn't overwritten by a
    /// no-op reconcile against the stale applied config.
    var appliedRoot: PaneConfig?
    /// Forwards each live group's changes to this controller so SwiftUI `onChange`
    /// observers of the computed `tabs` / `selectedTabID` proxies still fire.
    private var groupObservers: [AnyCancellable] = []

    /// Stable logical identity, persisted as `WindowConfig.id`. Unlike the NSWindow or this
    /// controller (both destroyed on close), this id lets an undo snapshot match — and, when
    /// the window was closed, recreate — the same logical window, and lets opening a config
    /// update the window it describes. A window from a config or session takes that entry's id.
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

    /// The pane at `point` (window coordinates), shared by focus-follows-click (ContentView's
    /// mouse monitor) and focus-follows-responder (`firstResponderDidChange`). Prefers the
    /// deepest visible leaf containing the point (their frames are current); `last` picks the
    /// deepest, so a point inside an in-tab split resolves to the actual sub-pane, not the outer
    /// container. If no leaf matches, the point is a container's own chrome (its tab bar/sidebar)
    /// *only* when it falls outside that container's content region — the content area belongs
    /// to descendant leaves, so it must never resolve to the ancestor, even when a descendant
    /// leaf's frame hasn't been measured yet (a nested single-tab group can report a zero frame).
    /// Guarding on the content region keeps a point on a leaf's own strip from being
    /// misattributed to its parent container.
    func pane(at point: NSPoint) -> TabGroup? {
        visibleLeafGroups.last(where: { $0.frameInWindow.contains(point) })
            ?? visibleContainerGroups.last(where: {
                $0.frameInWindow.contains(point) && !$0.contentFrameInWindow.contains(point)
            })
    }

    /// Make the pane holding the window's new first responder the active one, so the highlight
    /// follows keyboard focus wherever it lands — Tab traversal off a page into a neighboring
    /// pane, a page or control taking focus itself — the way a click does. Only marks the pane:
    /// focus is already in it, so unlike `activatePane` this doesn't refocus its surface (which
    /// would pull focus out of, say, its URL bar). Called by `DeepscapeWindow.makeFirstResponder`.
    func firstResponderDidChange(to responder: NSResponder?) {
        guard let view = responder as? NSView, let window, view.window === window else { return }
        // Deferred: a responder change can happen inside a SwiftUI update pass, where
        // publishing `activeGroupID` is unsafe. Dropped if focus has moved on meanwhile.
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, window.firstResponder === view else { return }
            let frame = view.convert(view.bounds, to: nil)
            guard let group = self.pane(at: NSPoint(x: frame.midX, y: frame.midY)),
                  group.id != self.activeGroupID else { return }
            sessionLog("WindowController: focus moved into pane \(group.selectedTab?.title ?? "?") — activating it")
            self.activeGroupID = group.id
        }
    }

    /// Make the active pane's selected surface the window's first responder, so keyboard
    /// focus follows the highlighted pane. Safe to call when views aren't ready yet
    /// (`focusView` no-ops until the view exists).
    func focusActivePaneSurface() {
        tabViewStore?.focusView(for: activeGroup.selectedTab?.surfaceID)
    }

    /// Bring a surface to the foreground: select its owning tab, make that pane active,
    /// raise the window, and activate the app. Used when a system-notification banner for
    /// this surface is clicked. No-op if this window no longer owns the surface.
    func focusSurface(_ surfaceID: UUID) {
        guard let (group, index) = tabLocation(forSurface: surfaceID) else { return }
        revealGroup(group, selectTab: group.tabs[index].id)
    }

    /// Focus a surface *without* raising the window or activating the app: select its owning
    /// tab (and any ancestor tabs on the path to it), make its pane active, and give its view
    /// keyboard focus. Used on JS-dialog dismiss to return focus to the page that owned the
    /// dialog — which is what makes its tab the active one and clears the pending-dialog
    /// highlight — while leaving the window ordering the user already chose untouched. No-op if
    /// this window no longer owns the surface.
    func focusSurfaceInPlace(_ surfaceID: UUID) {
        guard let (group, index) = tabLocation(forSurface: surfaceID) else { return }
        focusGroup(group, selectTab: group.tabs[index].id)
    }

    /// Where the tab owning `surfaceID` sits in this window's pane tree — its group and index,
    /// so callers can mutate it in place (`group.tabs[index]`) — or nil if no tab here owns it.
    /// The one surface-to-tab lookup for the handlers that relay a surface's events (titles,
    /// args, focus, suspension) to its tab.
    func tabLocation(forSurface surfaceID: UUID) -> (group: TabGroup, index: Int)? {
        for group in rootPane.allGroups {
            if let index = group.tabs.firstIndex(where: { $0.surfaceID == surfaceID }) {
                return (group, index)
            }
        }
        return nil
    }

    /// Bring `group`'s pane to the foreground: raise and key this window, activate the app,
    /// then focus the group in place. Used by banner-click focus (`focusSurface`) and the
    /// layout-tree navigator.
    func revealGroup(_ group: TabGroup, selectTab: UUID?) {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        focusGroup(group, selectTab: selectTab)
    }

    /// Select every ancestor tab on the path to `group` — so a group nested behind unselected
    /// parent tabs isn't left hidden — then optionally select `selectTab` within it and make it
    /// the active pane. The in-place part of `revealGroup`, without raising the window.
    func focusGroup(_ group: TabGroup, selectTab: UUID?) {
        for (ancestor, ancestorTabID) in rootPane.revealPath(to: group) ?? [] {
            ancestor.select(ancestorTabID)
        }
        if let selectTab { group.select(selectTab) }
        activatePane(group)
    }

    /// Make `group` the active pane and focus its selected tab's surface. Used by
    /// keyboard navigation so panes behave like windows.
    func activatePane(_ group: TabGroup) {
        activeGroupID = group.id
        tabViewStore?.focusView(for: group.selectedTab?.surfaceID)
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
        return activeGroup.selectedTab?.displayTitle ?? "Window"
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
        sessionLog("receiveTab: [\(tab.title)] surfaceID=\(tab.surfaceID?.uuidString.prefix(4) ?? "nil") into group \(ObjectIdentifier(group).hashValue & 0xffff) at \(i) select=\(select)")
        group.tabs.insert(tab, at: i)
        if select || group.selectedTabID == nil {
            group.selectedTabID = tab.id
            activeGroupID = group.id
        }
    }

    /// `toolbarHidden` starts the new window's single-tab group with its tab bar hidden
    /// (a `window.open()` popup) — safe because the group holds one tab; the invariant
    /// reveals the bar again if a second tab ever lands here.
    func adoptSingleTab(_ tab: Tab, toolbarHidden: Bool = false) {
        sessionLog("adoptSingleTab: [\(tab.title)] surfaceID=\(tab.surfaceID?.uuidString.prefix(4) ?? "nil") into new window's rootGroup \(ObjectIdentifier(rootGroup).hashValue & 0xffff)")
        rootGroup.tabs = [tab]
        rootGroup.toolbarHidden = toolbarHidden
        rootGroup.selectedTabID = tab.id
        rootPane = .group(rootGroup)
        activeGroupID = rootGroup.id
        appliedRoot = nil
        observeGroups()
        rootPaneToken = UUID()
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

    /// Surface ids currently on screen in this window: the selected tab of every visible leaf
    /// pane (one per pane in a split). These are the surfaces — browser or plugin — whose web
    /// views the drag shield covers while the window moves.
    var visibleSurfaceIDs: [UUID] { visibleLeafGroups.compactMap { $0.selectedTab?.surfaceID } }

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
    /// Window regions that overlay content (the traffic-light buttons, currently). Injected
    /// into the SwiftUI environment by `ContentView`; top-of-window controls read it via
    /// `ObstructionReader` to inset themselves clear of the lights. See `WindowObstruction`.
    @Published var obstructions: [WindowObstruction] = []
    var isFindBarVisible = false
    var alwaysOnTop = false
    var focusable = true
    /// Whether the native traffic-light buttons are hidden. Setting it is the single trigger
    /// that reflows top-of-window controls: it flips the buttons and recomputes obstructions,
    /// so every caller just assigns the property (no separate button/obstruction bookkeeping).
    /// `didSet` doesn't fire from `init`, so `install()` recomputes obstructions explicitly.
    @Published var trafficLightsHidden = false {
        didSet {
            guard let window else { return }
            for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(buttonType)?.isHidden = trafficLightsHidden
            }
            updateObstructions()
        }
    }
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
    /// The window's title (see `WindowConfig.title`); nil shows the app name.
    var title: String? {
        didSet { updateWindowTitle() }
    }
    /// The window's starting directory (see `WindowConfig.initialDir`).
    var initialDir: String?
    /// The window's remembered placements; created when the controller is installed on its window.
    private(set) var placementTracker: WindowPlacementTracker?
    weak var window: NSWindow?
    /// Set by ContentView so pane context-menu actions (reload) can reach surfaces.
    weak var tabViewStore: TabViewStore?

    /// The profile new tabs in this window get by default. A normal window uses the default
    /// persistent profile; a privacy window uses the shared ephemeral one. Assigned once at
    /// creation by `WindowManager`. It only seeds *new* tabs — each tab then carries its own
    /// profile (see `Surface.profileKind`), so a moved tab keeps its own.
    var profile: Profile = ProfileManager.shared.defaultProfile

    /// Whether this window creates private tabs by default. Drives the privacy-mode marker in
    /// the new-tab chooser.
    var isPrivacy: Bool { profile.kind == .privacy }

    private var focusObservers: [NSObjectProtocol] = []
    var toolbarMenuItems: [String: NSMenuItem] = [:]
    lazy var menu: NSMenu = buildToolbarMenu()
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

    /// Recompute the window's content obstructions — currently the union of the visible
    /// traffic-light buttons, in window base coordinates. Empty when the lights are hidden
    /// or the window is full screen (macOS moves them out of the content region there), so
    /// consumers get zero insets without knowing the window's chrome rules. Called whenever
    /// something that moves the lights changes: window resize, full-screen toggle, or the
    /// `trafficLightsHidden` config.
    func updateObstructions() {
        guard let window, !trafficLightsHidden, !isFullScreen else {
            if !obstructions.isEmpty { obstructions = [] }
            return
        }
        let buttons: [NSView] = [.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window.standardWindowButton($0) }
            .filter { !$0.isHidden }
        guard !buttons.isEmpty else {
            if !obstructions.isEmpty { obstructions = [] }
            return
        }
        // convert(_:to: nil) yields window base coordinates, matching PaneFrameReporter.
        let union = buttons.reduce(CGRect.null) { $0.union($1.convert($1.bounds, to: nil)) }
        let resolved = [WindowObstruction(frame: union, kind: .trafficLights)]
        if resolved != obstructions { obstructions = resolved }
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
        let tracker = WindowPlacementTracker(window: window) { SessionManager.shared.markDirty() }
        tracker.isTransient = { [weak self] in self?.isZoomed == true || self?.isFullScreen == true }
        placementTracker = tracker
        configureWindowChrome()
        // The buttons may not be laid out yet on the first pass; recompute now and once the
        // run loop has positioned them.
        updateObstructions()
        DispatchQueue.main.async { [weak self] in self?.updateObstructions() }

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
        ) { [weak self] _ in
            self?.isFullScreen = true
            self?.updateObstructions()
        }
        let exitFullScreen = NotificationCenter.default.addObserver(
            forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main
        ) { [weak self] _ in
            self?.isFullScreen = false
            self?.updateObstructions()
        }
        let didResize = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: window, queue: .main
        ) { [weak self] _ in self?.updateObstructions() }
        let willClose = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.hideLightbox()
            // Return any detached content this window holds to its placeholder(s) before the
            // tabs are cleared, so closing the detached window brings the content back (skipped
            // during app termination so the session persists both windows for restore).
            self.returnDetachedContentOnClose()
            sessionLog("WindowController: clearing tabs on window close")
            for group in self.rootPane.allGroups { group.tabs = [] }
        }
        focusObservers = [becomeKey, resignKey, enterFullScreen, exitFullScreen, didResize, willClose]

        updateWindowTitle()
    }

    private func updateWindowTitle() {
        guard let window else { return }
        window.title = title.flatMap { $0.isEmpty ? nil : $0 } ?? "Deepscape"
    }

    /// Move the window to its resolved placement, on `fallback` when none of its remembered
    /// displays is connected (see `WindowPlacementTracker.place`).
    func placeWindow(fallback: NSScreen?) {
        placementTracker?.place(fallback: fallback)
    }

    /// The toolbar defaults a group inherits when its node doesn't override them.
    /// Chrome is a per-group concern now, so these come from app-wide settings and
    /// fixed defaults — not from the window config.
    var buildDefaults: PaneBuilder.BuildDefaults {
        PaneBuilder.BuildDefaults(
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
                sessionLog("WindowController: duplicate config key resolved to \"\(key)\"")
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
                         reusing oldTab: Tab?, defaults: PaneBuilder.BuildDefaults) -> Tab {
        let id = oldTab?.id ?? UUID()
        switch child {
        case .surface(let surface):
            // A config-built surface inherits this window's default browsing profile. Safe on
            // reload: only default-profile windows are config-backed (privacy windows are never
            // config-driven), so this is a no-op there; it's what stamps a privacy window's
            // initial tab (and a `createBrowserWindow` tab) with its profile.
            var tab = Tab(id: id, from: surface, configKey: configKey)
            tab.updateSurface { $0.profileKind = profile.kind }
            return tab
        case .split, .group:
            if let oldTab, Self.structureMatches(oldTab.pane, child) {
                reconcilePane(oldTab.pane, child, defaults: defaults)
                // An explicit config title is user-chosen (sticky); with none, keep the
                // live tab's title and its auto-managed flag.
                return Tab(id: id, title: child.title ?? oldTab.title,
                           autoTitle: child.autoTitle ?? (child.title == nil ? oldTab.autoTitle : false),
                           configKey: configKey, styleOverride: child.style,
                           detachLinkID: child.detachLinkID.flatMap(UUID.init(uuidString:)) ?? oldTab.detachLinkID,
                           pane: oldTab.pane)
            }
            let pane = PaneBuilder.build(child, defaults: defaults)
            return Tab(id: id, title: child.title ?? PaneBuilder.defaultContainerTitle,
                       autoTitle: child.autoTitle ?? (child.title == nil),
                       configKey: configKey, styleOverride: child.style,
                       detachLinkID: child.detachLinkID.flatMap(UUID.init(uuidString:)),
                       pane: pane)
        }
    }

    /// Key-based diffing: match a group's existing tabs to new child configs by config
    /// key, reusing tab identities (and their live surfaces / nested panes) where
    /// possible. Unmatched children get fresh UUIDs; removed tabs drop out.
    private func reconcileTabs(in group: TabGroup, with children: [PaneConfig], selected: Int?, defaults: PaneBuilder.BuildDefaults) {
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
        sessionLog("WindowController: reconcileTabs reused=\(reused) created=\(created) removed=\(oldTabs.count - reused)")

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
            sessionLog("WindowController: reconciled scene in place (\(rootPane.allGroups.count) pane(s))")
            return
        }

        appliedRoot = scene
        rootPane = PaneBuilder.build(scene, defaults: defaults)
        // Restore the active (focused) pane from the config's `active` marker, falling
        // back to the first pane.
        activeGroupID = Self.activeGroup(in: rootPane, config: scene)?.id
            ?? rootPane.allGroups.first?.id ?? rootGroup.id
        observeGroups()
        rootPaneToken = UUID()
        sessionLog("WindowController: built pane tree with \(rootPane.allGroups.count) pane(s)")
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
    private func reconcilePane(_ node: PaneNode, _ config: PaneConfig, defaults: PaneBuilder.BuildDefaults) {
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
        sessionLog("WindowController: lightbox shown")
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
        sessionLog("WindowController: lightbox hidden")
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
            sessionLog("WindowController: unzoomed to \(NSStringFromRect(savedFrame))")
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
            sessionLog("WindowController: zoomed to \(NSStringFromRect(expandedFrame))")
        }
    }

    /// Configure the window from `config`. Placements only update what the window remembers;
    /// the caller places it (a new window must wait for SwiftUI's first layout pass).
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
        if let id = config.id { windowID = id }
        if let title = config.title { self.title = title }
        if let initialDir = config.initialDir { self.initialDir = initialDir }
        if let placements = config.placements { placementTracker?.setPlacements(placements) }
        applyScene(config)
        if let value = config.alwaysOnTop, value != alwaysOnTop {
            alwaysOnTop = value
            window?.level = value ? .floating : .normal
        }
        // Traffic lights are a window property, independent of any group's toolbar. Setting
        // the property flips the buttons and recomputes obstructions.
        if let value = config.trafficLightsHidden {
            trafficLightsHidden = value
        }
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
