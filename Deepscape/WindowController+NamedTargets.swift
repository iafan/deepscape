//
//  WindowController+NamedTargets.swift
//  Deepscape
//
//  The per-window half of named link targets (see `NamedTarget`): finding a target pane in
//  this window, loading a URL into it, creating it, and unlinking it. `SurfaceRegistry`'s
//  `openInTarget` picks which window each step runs in.
//

import AppKit

extension WindowController {

    /// The surface of the pane named `target` in this window, if any.
    func surfaceID(forTarget target: NamedTarget) -> UUID? {
        allTabs.first { $0.surface?.target == target }?.surfaceID
    }

    /// The scope the pane showing `surfaceID` opens named targets in. A target pane shares its
    /// opener's scope, so the panes one opener created can name each other — as windows of one
    /// browsing context group do. Any other pane gets its own scope on first use, saved on it.
    func targetScope(forOpener surfaceID: UUID) -> String? {
        guard let (group, index) = tabLocation(forSurface: surfaceID),
              let surface = group.tabs[index].surface else { return nil }
        if let scope = surface.targetScope ?? surface.target?.scope { return scope }
        let scope = TargetScope.mint()
        group.tabs[index].updateSurface { $0.targetScope = scope }
        return scope
    }

    /// Load `content` into the existing target pane `surfaceID` and, unless `background`, bring it
    /// into view.
    func loadTarget(_ surfaceID: UUID, content: TargetContent, focus: Bool, background: Bool) {
        guard let (group, index) = tabLocation(forSurface: surfaceID),
              let surface = group.tabs[index].surface else { return }
        if group.tabs[index].suspension != nil {
            // The page stashed at suspension would restore over the one being opened.
            SurfaceRegistry.shared.takeRestoreState(for: surfaceID)
            group.tabs[index].suspension = nil
        }
        switch (surface.content, content) {
        case (.browser, .browser(let url)):
            if let coordinator = tabViewStore?.coordinator(for: surfaceID),
               let webView = coordinator.wkWebView {
                // A navigation of the live page, so Back returns to the previous one.
                coordinator.currentURL = url
                WebView.load(url, in: webView)
            } else {
                // No page yet (its open card, or just woken): it loads its live location when
                // shown. A seed would win over that and keep the open card up, so it's dropped.
                group.tabs[index].updateSurface {
                    $0.browser?.initialUrl = nil
                    $0.browser?.currentUrl = url
                }
            }
        case (.plugin(let name), .plugin(let newName, let args)) where name == newName:
            // The app gets the new args as its stdin `args` event (see `AppPage.setArgs`).
            group.tabs[index].updateSurface { $0.args = args }
        default:
            // Another kind: the pane rebuilds as it, keeping its identity and name.
            let (newContent, args) = content.surfaceContent
            group.tabs[index].updateSurface {
                $0.content = newContent
                $0.args = args
            }
        }
        if !background { showTarget(tabID: group.tabs[index].id, in: group, focus: focus) }
    }

    /// Create the pane named `target` showing `content`, placed per `features` beside the pane
    /// showing `anchorID` (the opener, or the `of` pane). It takes the opener's profile, so a
    /// private opener's targets stay private. In the `background` it's a tab left unselected,
    /// whatever the features ask for.
    func createTarget(_ target: NamedTarget, content: TargetContent, features: TargetFeatures,
                      beside anchorID: UUID, profileKind: ProfileKind, background: Bool) {
        let (surfaceContent, args) = content.surfaceContent
        var surface = Surface(content: surfaceContent, args: args, profileKind: profileKind)
        surface.target = target
        let tab = Tab(title: "", surface: surface)
        if background, let anchor = tabLocation(forSurface: anchorID) {
            anchor.group.tabs.insert(tab, at: anchor.index + 1)
            return
        }
        placeNewTab(tab, placement: features.placement, focus: features.focus,
                    beside: anchorID, profileKind: profileKind)
    }

    /// Place a new `tab` beside the pane showing `anchorID`: a tab after it, a split of its tab,
    /// or a window of its own in `profileKind`'s profile. Shared by named targets
    /// (`createTarget`) and an app's owned panes being shown (`OwnedSurfaces.show`).
    func placeNewTab(_ tab: Tab, placement: TargetFeatures.Placement, focus: Bool,
                     beside anchorID: UUID, profileKind: ProfileKind) {
        let anchor = tabLocation(forSurface: anchorID)
        let group = anchor?.group ?? activeGroup

        switch placement {
        case .tab:
            // Shown at once, as a browser shows a newly named window.
            group.tabs.insert(tab, at: anchor.map { $0.index + 1 } ?? group.tabs.count)
            group.selectedTabID = tab.id
            if focus { revealGroup(group, selectTab: tab.id) }
        case .split(let edge):
            // The anchor's tab is split, not the pane holding it: the new pane and the anchor
            // share that tab, leaving the tab's siblings and the window's panes as they are.
            // An anchor that already is a pane of a split tab (the only tab in its group) gets
            // a sibling pane in that split instead, rather than a tab bar nested inside it.
            let newGroup: TabGroup?
            if group.tabs.count == 1, rootPane.revealPath(to: group)?.isEmpty == false {
                let sibling = TabGroup(tabs: [tab])
                insertGroup(sibling, beside: group, orientation: edge.orientation, leading: edge.leading)
                newGroup = sibling
            } else if let anchor {
                newGroup = splitTab(id: group.tabs[anchor.index].id, in: group,
                                    orientation: edge.orientation, adding: tab, leading: edge.leading)
            } else {
                newGroup = nil
            }
            guard let newGroup else {
                // The anchor is gone (or no longer a single surface): a tab keeps the pane.
                group.tabs.append(tab)
                group.selectedTabID = tab.id
                return
            }
            if focus { revealGroup(newGroup, selectTab: tab.id) }
        case .window:
            _ = WindowManager.shared.createWindow(liveTab: tab,
                                                  profile: ProfileManager.shared.profile(for: profileKind))
        }
    }

    /// Clear the target name of the pane in tab `tabID`, so its opener no longer drives it; the
    /// opener's next open under that name creates a new pane.
    func unlinkTarget(tabID: UUID, in group: TabGroup) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        group.tabs[index].updateSurface { $0.target = nil }
    }

    /// Bring the target into view: select its tab (and the tabs on the path to it) and order
    /// its window front — a target in another window would otherwise load behind the opener.
    /// Without `focus` the window isn't made key, so the keyboard stays in the opener; with it,
    /// the target becomes the active pane of the key window.
    private func showTarget(tabID: UUID, in group: TabGroup, focus: Bool) {
        if focus {
            revealGroup(group, selectTab: tabID)
            return
        }
        for (ancestor, ancestorTabID) in rootPane.revealPath(to: group) ?? [] {
            ancestor.select(ancestorTabID)
        }
        group.select(tabID)
        guard let window, !window.isKeyWindow else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.orderFront(nil)
    }
}
