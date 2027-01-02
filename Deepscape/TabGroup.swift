//
//  TabGroup.swift
//  Deepscape
//
//  Runtime layout model for split views (the live counterpart to PaneConfig).
//  A window's split content is a tree of PaneNodes: a SplitNode divides space
//  between children, and a TabGroup is a self-contained pane with its own tab
//  bar and tabs.
//

import Combine
import CoreGraphics
import Foundation

/// A live pane holding its own set of tabs and selection — the tiling unit.
final class TabGroup: ObservableObject, Identifiable {
    let id = UUID()
    @Published var tabs: [Tab] { didSet { enforceToolbarInvariant() } }
    @Published var selectedTabID: UUID?
    /// Index accented while its context menu is open (mirrors the window tab bar).
    @Published var accentedIndex: Int?
    /// This pane's rect in its window's base coordinate system (NOT screen coords),
    /// kept current by PaneView. Stored window-relative so it stays valid when the
    /// window moves; convert to screen with `window.convertToScreen` at use time.
    /// Not @Published — read on demand during navigation, not observed.
    var frameInWindow: CGRect = .zero
    /// Fires (with the new frame) when `frameInWindow` is re-measured after a relayout — the
    /// observe-on-demand counterpart to reading `frameInWindow`. Kept off `@Published` so a
    /// resize/drag re-rendering the pane doesn't also re-render every view holding the group;
    /// only deliberate subscribers (the navigation highlight, which must follow a pane resize)
    /// listen. Sent by the `PaneFrameReporter` that owns `frameInWindow`.
    let frameInWindowChanged = PassthroughSubject<CGRect, Never>()
    /// This pane's CONTENT area (the region below/beside the tab strip) in window base
    /// coords, kept current by PaneView alongside `frameInWindow`. Used to preview the
    /// area a tab-content split will affect. Equals `frameInWindow` when the toolbar is
    /// hidden. Not @Published — read on demand.
    var contentFrameInWindow: CGRect = .zero
    /// Per-pane chrome; falls back to the window default when nil at build time.
    /// @Published so a pane's own context menu can hide its tab bar or change its
    /// toolbar size and have just that pane re-render. `var` also lets a collapse fold
    /// a pane's chrome into the stable root group.
    @Published var toolbarHidden: Bool { didSet { enforceToolbarInvariant() } }
    @Published var toolbarStyle: ToolbarStyle
    @Published var toolbarPosition: ToolbarPosition
    /// Width (points) of a vertical (left/right) tab menu. Set from config and mutated
    /// live by dragging the sidebar divider. Ignored for top/bottom positions.
    @Published var toolbarWidth: CGFloat

    init(tabs: [Tab], selectedTabID: UUID? = nil,
         toolbarHidden: Bool = false, toolbarStyle: ToolbarStyle = .large,
         toolbarPosition: ToolbarPosition = .top,
         toolbarWidth: CGFloat = TabGroup.defaultToolbarWidth) {
        self.tabs = tabs
        self.selectedTabID = selectedTabID ?? tabs.first?.id
        // A multi-tab group always shows its bar (see enforceToolbarInvariant); clamp
        // here too since didSet does not fire during init.
        self.toolbarHidden = toolbarHidden && tabs.count < 2
        self.toolbarStyle = toolbarStyle
        self.toolbarPosition = toolbarPosition
        self.toolbarWidth = toolbarWidth
    }

    /// Default vertical sidebar width, and the drag clamp bounds.
    static let defaultToolbarWidth: CGFloat = 200
    static let minToolbarWidth: CGFloat = 60
    static let maxToolbarWidth: CGFloat = 600

    var selectedTab: Tab? {
        tabs.first { $0.id == selectedTabID }
    }

    /// Force the tab bar visible whenever the pane holds two or more tabs — hiding it
    /// would leave no way to see or switch between them and makes keyboard navigation
    /// unpredictable. Enforced from both `tabs` and `toolbarHidden` didSet (and init),
    /// so the stored `toolbarHidden` is always truthful no matter which caller grew the
    /// tab list or set the flag. Adding a second tab to a hidden pane reveals the bar;
    /// the preference is not restored if the pane later drops back to one tab.
    private func enforceToolbarInvariant() {
        if toolbarHidden && tabs.count >= 2 { toolbarHidden = false }
    }

    func select(_ tabID: UUID) {
        guard tabs.contains(where: { $0.id == tabID }) else { return }
        selectedTabID = tabID
    }
}

/// A node in the live pane tree. Everything that fills a rectangle is a `PaneNode`:
/// a `.surface` leaf (one app view), a `.split` (divided space), or a `.group`
/// (a tab bar hosting panes). The three are uniform — a split is a pane just as a
/// surface is; a surface is simply the leaf case. Used for the window root, a
/// split's children, and a tab's content alike.
enum PaneNode: Identifiable, Equatable {
    case surface(Surface)
    case split(SplitNode)
    case group(TabGroup)

    var id: UUID {
        switch self {
        case .surface(let surface): return surface.id
        case .split(let node): return node.id
        case .group(let group): return group.id
        }
    }

    /// Every tab group in this subtree, depth-first — descending into each tab's
    /// own `pane`, so nested (in-tab) splits are reached too.
    var allGroups: [TabGroup] {
        switch self {
        case .surface: return []
        case .group(let group): return [group] + group.tabs.flatMap { $0.pane.allGroups }
        case .split(let node): return node.children.flatMap { $0.allGroups }
        }
    }

    /// Every split in this subtree, outermost first, including those inside tabs.
    var allSplits: [SplitNode] {
        switch self {
        case .surface: return []
        case .group(let group): return group.tabs.flatMap { $0.pane.allSplits }
        case .split(let node): return [node] + node.children.flatMap { $0.allSplits }
        }
    }

    /// The groups laid out side by side in this node's area, not descending into their tabs
    /// (unlike `allGroups`), whose groups may be off screen. Together they cover the area.
    var tiledGroups: [TabGroup] {
        switch self {
        case .surface: return []
        case .group(let group): return [group]
        case .split(let node): return node.children.flatMap { $0.tiledGroups }
        }
    }

    /// The `(group, tabID)` selections needed to make `target` visible from this node: at
    /// each ancestor group on the path, the tab whose pane subtree contains `target`.
    /// Splits show all children, so they contribute no selection. Returns nil if `target`
    /// isn't in this subtree; an empty array if this node already is `target`. Selecting
    /// each returned tab reveals a group nested behind unselected parent tabs.
    func revealPath(to target: TabGroup) -> [(group: TabGroup, tabID: UUID)]? {
        switch self {
        case .surface:
            return nil
        case .group(let group):
            if group === target { return [] }
            for tab in group.tabs {
                if let deeper = tab.pane.revealPath(to: target) {
                    return [(group, tab.id)] + deeper
                }
            }
            return nil
        case .split(let node):
            for child in node.children {
                if let deeper = child.revealPath(to: target) { return deeper }
            }
            return nil
        }
    }

    /// For every surface in this subtree, the tabs to pass through to reach it, outermost
    /// first: at each ancestor group, the tab whose pane subtree holds it, ending with the
    /// tab that shows it. Splits contribute no tab. One walk covers every surface, unlike a
    /// per-surface search such as `revealPath(to:)`.
    var tabPaths: [UUID: [Tab]] {
        var paths: [UUID: [Tab]] = [:]
        func walk(_ node: PaneNode, _ prefix: [Tab]) {
            switch node {
            case .surface(let surface): paths[surface.id] = prefix
            case .group(let group): for tab in group.tabs { walk(tab.pane, prefix + [tab]) }
            case .split(let split): for child in split.children { walk(child, prefix) }
            }
        }
        walk(self, [])
        return paths
    }

    /// The tab around `target` that has claims, with its group; nil when none does. At most one can, as
    /// claims don't nest.
    func claimingTab(around target: TabGroup) -> (group: TabGroup, tab: Tab)? {
        (revealPath(to: target) ?? []).lazy.compactMap { step in
            step.group.tabs.first { $0.id == step.tabID && !$0.claims.isEmpty }.map { (step.group, $0) }
        }.first
    }

    /// The port base that applies to a surface: that of its own tab or of one around it.
    func portBase(forSurface surfaceID: UUID) -> Int? {
        tabPaths[surfaceID]?.lazy.compactMap(\.claims.portBase).first
    }

    /// Every surface (leaf) id in this subtree, depth-first — the keys under which this
    /// pane's live views live in `SurfaceRegistry`.
    var allSurfaceIDs: [UUID] { allSurfaces.map(\.id) }

    /// Every surface in this subtree, including a split's bare ones, which no tab stands for.
    var allSurfaces: [Surface] {
        switch self {
        case .surface(let surface): return [surface]
        case .group(let group): return group.tabs.flatMap { $0.pane.allSurfaces }
        case .split(let node): return node.children.flatMap { $0.allSurfaces }
        }
    }

    static func == (lhs: PaneNode, rhs: PaneNode) -> Bool {
        switch (lhs, rhs) {
        case (.surface(let a), .surface(let b)): return a == b
        case (.split(let a), .split(let b)): return a === b
        case (.group(let a), .group(let b)): return a === b
        default: return false
        }
    }
}

/// A split container with mutable size ratios.
final class SplitNode: ObservableObject, Identifiable {
    let id = UUID()
    /// The smallest share of a split a pane can be sized to.
    static let minRatio = 0.05
    let orientation: PaneOrientation
    /// Child panes. Mutable so interactive split/close can restructure the tree in
    /// place (preserving other panes' surfaces). @Published so the split view relays out.
    @Published var children: [PaneNode]
    /// Size fraction per child, summing to 1. Divider drags mutate it live; it's saved with
    /// the layout (session, export) as the split's `ratios`.
    @Published var ratios: [Double]

    init(orientation: PaneOrientation, children: [PaneNode], ratios: [Double]?) {
        self.orientation = orientation
        self.children = children
        self.ratios = SplitNode.normalize(ratios, count: children.count)
    }

    /// Insert a child beside the one at `index` — after it, or before it when `leading`. The
    /// new child takes 1/N of the split (N counting it) and the others shrink in proportion,
    /// so equal panes stay equal and dragged sizes keep their relative shares. The inverse of
    /// `removeChild`, so adding, removing and re-adding a pane lands on the same ratios.
    func insertChild(_ child: PaneNode, beside index: Int, leading: Bool = false) {
        insertChild(child, at: leading ? index : index + 1)
    }

    /// Insert a child so it lands at `slot`, sized as `ratios(insertingAt:)` says.
    func insertChild(_ child: PaneNode, at slot: Int) {
        let slot = min(slot, children.count)
        let newRatios = ratios(insertingAt: slot)
        children.insert(child, at: slot)
        ratios = newRatios
    }

    /// The ratios the split would have with a child added at `slot`. Also draws the menu
    /// highlight that previews the insertion.
    func ratios(insertingAt slot: Int) -> [Double] {
        let share = 1.0 / Double(children.count + 1)
        // Ratios out of step with the children reset to equal shares rather than misalign.
        var result = SplitNode.normalize(ratios, count: children.count).map { $0 * (1 - share) }
        result.insert(share, at: slot)
        return result
    }

    /// Swap the child at `index` with the one after it. Each keeps its size.
    func swapChildren(at index: Int) {
        guard children.indices.contains(index + 1), ratios.indices.contains(index + 1) else { return }
        children.swapAt(index, index + 1)
        ratios.swapAt(index, index + 1)
    }

    /// Whether every child has the same size, within what a rounding error leaves.
    var isEven: Bool {
        guard let low = ratios.min(), let high = ratios.max() else { return true }
        return high - low < 0.001
    }


    /// Remove the child at `index`, giving its space back to the remaining panes in proportion
    /// to their shares — the inverse of `insertChild`.
    func removeChild(at index: Int) {
        guard children.indices.contains(index) else { return }
        children.remove(at: index)
        if ratios.indices.contains(index) { ratios.remove(at: index) }
        ratios = SplitNode.normalize(ratios, count: children.count)
    }

    /// Produce `count` ratios summing to 1, using `raw` when it matches in length.
    static func normalize(_ raw: [Double]?, count: Int) -> [Double] {
        guard count > 0 else { return [] }
        if let raw, raw.count == count {
            let total = raw.reduce(0, +)
            if total > 0 { return raw.map { $0 / total } }
        }
        return Array(repeating: 1.0 / Double(count), count: count)
    }
}

// MARK: - Building the runtime tree from config

enum PaneBuilder {
    /// The default label for a container (subdivided `.split` / wrapped `.group`) tab, which
    /// has no surface to derive a name from. Single source of truth for every site that
    /// falls back to it (split, wrap, config build, rename revert).
    static let defaultContainerTitle = "Group"

    /// A default tab label for a surface with no explicit title, from its kind.
    static func defaultTitle(forKind kind: TabApp?) -> String {
        switch kind ?? .browser {
        case .new: return "New Tab"
        case .browser: return "Browser"
        case .terminal: return "Terminal"
        case .plugin(let name): return name
        case .detachedPlaceholder: return "Detached"
        }
    }

    /// The window-level chrome defaults a container tab inherits when its config doesn't
    /// override them, and the profile of the window's new tabs, which configs never set. Passed as one value through the build/reconcile paths instead of
    /// spread across four arguments at every call site.
    struct BuildDefaults {
        var toolbarHidden: Bool
        var toolbarStyle: ToolbarStyle
        var toolbarPosition: ToolbarPosition
        var toolbarWidth: CGFloat
        var profileKind: ProfileKind
    }

    /// Build a live pane tree from a parsed PaneConfig. `defaults` are the window-level
    /// defaults a tab group inherits when it does not override them.
    static func build(_ config: PaneConfig, defaults: BuildDefaults) -> PaneNode {
        switch config {
        case .surface(let cfg):
            var surface = Surface(from: cfg)
            surface.profileKind = defaults.profileKind
            return .surface(surface)
        case .group(let cfg):
            var tabs = cfg.children.map { buildTab($0, defaults: defaults) }
            // A group is never empty: an empty group in a config falls back to a single
            // New Tab, just like a new window (see Tab.newTab).
            if tabs.isEmpty { tabs = [Tab.newTab()] }
            let selected: UUID?
            if let idx = cfg.selected, idx >= 0, idx < tabs.count {
                selected = tabs[idx].id
            } else {
                selected = tabs.first?.id
            }
            return .group(TabGroup(
                tabs: tabs,
                selectedTabID: selected,
                toolbarHidden: cfg.toolbarHidden ?? defaults.toolbarHidden,
                toolbarStyle: cfg.toolbarStyle ?? defaults.toolbarStyle,
                toolbarPosition: cfg.toolbarPosition ?? defaults.toolbarPosition,
                toolbarWidth: cfg.toolbarWidth.map { CGFloat($0) } ?? defaults.toolbarWidth
            ))
        case .split(let cfg):
            let children = cfg.children.map { build($0, defaults: defaults) }
            return .split(SplitNode(orientation: cfg.orientation,
                                    children: children, ratios: cfg.ratios))
        }
    }

    /// Build one tab (a group child) from a node config: the child's `title` is the
    /// tab label and the child (surface, split, or nested group) becomes its content.
    /// Nested containers start from the window defaults (a top tab bar, default size).
    /// `current` has the claims of a tab this one replaces, which it keeps.
    static func buildTab(_ config: PaneConfig, defaults: BuildDefaults,
                         current: TabClaims = TabClaims()) -> Tab {
        let config = config.settlingClaims(current: current)
        switch config {
        case .surface(let cfg):
            var tab = Tab(from: cfg, configKey: "")  // configKey assigned by reconcile
            tab.updateSurface { $0.profileKind = defaults.profileKind }
            return tab
        case .split, .group:
            let pane = build(config, defaults: defaults)
            // A config with an explicit title but no flag is user-chosen (sticky); a
            // defaulted "Group" label is auto-managed.
            return Tab(title: config.title ?? PaneBuilder.defaultContainerTitle,
                       autoTitle: config.autoTitle ?? (config.title == nil),
                       styleOverride: config.style,
                       detachLinkID: config.detachLinkID.flatMap(UUID.init(uuidString:)),
                       claims: config.tabNode.claims, pane: pane)
        }
    }
}
