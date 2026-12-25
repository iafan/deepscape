//
//  WindowController+LayoutHistory.swift
//  Deepscape
//
//  Per-window pieces of app-wide layout undo/redo: capturing this window as a frozen
//  snapshot, and installing a snapshot back into it (reusing live surfaces so nothing
//  navigates or reloads). The history stack and change detection live in AppLayoutHistory;
//  `undoLayout`/`redoLayout` here just forward to it so the menu and leader key can call a
//  WindowController.
//

import AppKit

extension WindowController {

    // MARK: - Menu / leader actions (app-wide)

    func undoLayout() { AppLayoutHistory.shared.undo() }
    func redoLayout() { AppLayoutHistory.shared.redo() }

    // MARK: - Capture

    /// Freeze this window as a snapshot: a deep clone of its tree (surfaces kept by value, so
    /// ids survive) plus the window-level attributes needed to recreate/reconfigure it.
    func captureWindowSnapshot() -> WindowLayoutSnapshot {
        var activeCloneID: UUID?
        var rootCloneID: UUID?
        let root = LayoutClone.clone(
            rootPane,
            activeSourceID: activeGroupID,
            rootSourceID: rootGroup.id,
            activeCloneID: &activeCloneID,
            rootCloneID: &rootCloneID
        )
        return WindowLayoutSnapshot(
            windowID: windowID,
            root: root,
            activeGroupID: activeCloneID ?? activeGroupID,
            rootGroupID: rootCloneID ?? rootGroup.id,
            title: title,
            initialDir: initialDir,
            frame: window?.frame,
            placements: placementTracker?.placements ?? [],
            alwaysOnTop: alwaysOnTop,
            focusable: focusable,
            trafficLightsHidden: trafficLightsHidden,
            styleOverride: styleOverride,
            personalization: personalization,
            apps: apps,
            profileKind: profile.kind
        )
    }

    // MARK: - Restore

    /// Install a fresh clone of `snapshot` as this window's content and configuration.
    /// Rebinds leaves to their current live surfaces (so nothing navigates), reuses the
    /// stable `rootGroup`, and reapplies the window flags. `applyFrame` is false when the
    /// caller (a freshly created window) applies the frame itself after SwiftUI's first
    /// layout pass.
    func installWindowSnapshot(_ snapshot: WindowLayoutSnapshot, applyFrame: Bool) {
        var activeCloneID: UUID?
        var rootCloneID: UUID?
        var tree = LayoutClone.clone(
            snapshot.root,
            activeSourceID: snapshot.activeGroupID,
            rootSourceID: snapshot.rootGroupID,
            activeCloneID: &activeCloneID,
            rootCloneID: &rootCloneID
        )
        rebindSurfacesToCurrent(&tree)

        var newActiveID = activeCloneID
        tree = foldRootGroup(tree, rootCloneID: rootCloneID, newActiveID: &newActiveID)

        rootPane = tree
        activeGroupID = newActiveID ?? rootPane.allGroups.first?.id ?? rootGroup.id
        // A restore is an interactive layout change, not a config reload.
        markInteractiveLayoutChange()
        observeGroups()
        rootPaneToken = UUID()

        // Window-level attributes (mirrors WindowController.apply, minus scene handling).
        title = snapshot.title
        initialDir = snapshot.initialDir
        placementTracker?.setPlacements(snapshot.placements)
        apps = snapshot.apps
        focusable = snapshot.focusable
        personalization = snapshot.personalization
        styleOverride = snapshot.styleOverride
        if alwaysOnTop != snapshot.alwaysOnTop {
            alwaysOnTop = snapshot.alwaysOnTop
            window?.level = alwaysOnTop ? .floating : .normal
        }
        trafficLightsHidden = snapshot.trafficLightsHidden
        if applyFrame, let frame = snapshot.frame { window?.setFrame(frame, display: true) }

        // Revive any surface this snapshot re-references synchronously — before the view tree
        // re-renders — so a closed surface still within its grace window drops its tombstone
        // and `view(for:)` returns its live view instead of a blank placeholder.
        SurfaceRegistry.shared.gcUnreferenced()
        focusActivePaneSurface()
    }

    /// Swap each leaf's frozen `Surface` for the registry's *current* value of the same id
    /// **when the app kind still matches**, so the same live view is reused and its content
    /// (URL/cwd) isn't rewound. When the kind differs — e.g. undoing a chooser→browser change,
    /// or the surface is no longer live — the captured value is used instead, so the leaf is
    /// rebuilt as the snapshot's kind (a browser reverts to a blank chooser). Ids the registry
    /// no longer knows likewise keep the captured value (rebuilt fresh, or revived within the
    /// close grace window).
    private func rebindSurfacesToCurrent(_ node: inout PaneNode) {
        func rebind(_ n: PaneNode) -> PaneNode {
            switch n {
            case .surface(let surface):
                if let live = SurfaceRegistry.shared.cachedSurface(for: surface.id), live.app == surface.app {
                    return .surface(live)
                }
                return .surface(surface)
            case .split(let split):
                split.children = split.children.map { rebind($0) }
                return .split(split)
            case .group(let group):
                group.tabs = group.tabs.map { tab in
                    var copy = tab
                    copy.pane = rebind(tab.pane)
                    return copy
                }
                return .group(group)
            }
        }
        node = rebind(node)
    }

    /// Reuse the stable `rootGroup` in place of the cloned group that stood for it, so the
    /// plain-window reconcile path (`applyScene`'s `rootIsStableGroup`) keeps working. The
    /// `rootGroup` is only ever the tree root or a split's direct child, so recursing into
    /// split children (not tab panes) suffices.
    private func foldRootGroup(_ node: PaneNode, rootCloneID: UUID?, newActiveID: inout UUID?) -> PaneNode {
        guard let rootCloneID else { return node }
        switch node {
        case .surface:
            return node
        case .group(let group) where group.id == rootCloneID:
            rootGroup.tabs = group.tabs
            rootGroup.selectedTabID = group.selectedTabID
            rootGroup.toolbarHidden = group.toolbarHidden
            rootGroup.toolbarStyle = group.toolbarStyle
            rootGroup.toolbarPosition = group.toolbarPosition
            rootGroup.toolbarWidth = group.toolbarWidth
            if newActiveID == rootCloneID { newActiveID = rootGroup.id }
            return .group(rootGroup)
        case .group:
            return node
        case .split(let split):
            split.children = split.children.map {
                foldRootGroup($0, rootCloneID: rootCloneID, newActiveID: &newActiveID)
            }
            return .split(split)
        }
    }
}
