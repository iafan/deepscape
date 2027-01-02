//
//  WindowController+PaneTree.swift
//  Deepscape
//
//  Pane-tree restructuring for split views: splitting a group or a tab's content,
//  wrapping a tab, group or split in an enclosing group and unwrapping it, closing a group,
//  and the tree-walking helpers (locate / replace / collapse) they share. The menu handlers
//  that invoke these live in `WindowController+PaneTabMenu` and `WindowController+SplitMenu`.
//

import Foundation

extension WindowController {

    // MARK: - Interactive split / close

    /// Split the active pane's selected tab. See `splitTab(id:in:orientation:)`. No-op unless
    /// the selected tab is a single surface.
    func splitActiveTab(_ orientation: PaneOrientation) {
        let group = activeGroup
        guard let tabID = group.selectedTabID else { return }
        splitTab(id: tabID, in: group, orientation: orientation)
    }

    /// Divide `group`'s area in half along `orientation`: a new split takes its slot, holding
    /// the group and a new blank group, which gets focus (it shows the Browser/Terminal selector).
    /// The split is always a new one, even inside a split of the same orientation: a closed
    /// pane's space goes to its siblings, so closing either half gives it all to the other and
    /// no other pane changes size. `insertGroup` adds a sibling instead.
    @discardableResult
    func splitGroup(_ group: TabGroup, orientation: PaneOrientation) -> TabGroup {
        let newGroup = blankGroup(matching: group)
        nestInSplit(newGroup, beside: group, orientation: orientation)
        commitLayoutChange()
        activeGroupID = newGroup.id
        sessionLog("WindowController: split active pane \(orientation)")
        return newGroup
    }

    /// A group holding a New Tab, with `group`'s tab bar size and visibility, for a pane opened
    /// next to it.
    func blankGroup(matching group: TabGroup) -> TabGroup {
        TabGroup(tabs: [Tab.newTab()], toolbarHidden: group.toolbarHidden, toolbarStyle: group.toolbarStyle)
    }

    /// Replace `group` in the tree with a split of it and `newGroup`, half each.
    private func nestInSplit(_ newGroup: TabGroup, beside group: TabGroup, orientation: PaneOrientation,
                             leading: Bool = false) {
        let pair: [PaneNode] = leading ? [.group(newGroup), .group(group)] : [.group(group), .group(newGroup)]
        replaceGroupNode(group, with: .split(SplitNode(orientation: orientation, children: pair, ratios: nil)))
    }

    /// Insert `newGroup` beside `group` along `orientation` — after it, or before it when
    /// `leading`. In a split of that orientation it joins as a sibling with an equal share, so
    /// several named-target panes opened in turn come out even; anywhere else it splits `group`.
    private func insertGroup(_ newGroup: TabGroup, beside group: TabGroup, orientation: PaneOrientation,
                             leading: Bool) {
        if let (parent, index) = splitContaining(group), parent.orientation == orientation {
            parent.insertChild(.group(newGroup), beside: index, leading: leading)
        } else {
            nestInSplit(newGroup, beside: group, orientation: orientation, leading: leading)
        }
        commitLayoutChange()
    }

    /// Publish a change to the pane tree: watch its current groups, re-render it, and detach it
    /// from the JSON scene, which interactive changes aren't written back to.
    func commitLayoutChange() {
        observeGroups()
        rootPaneToken = UUID()
        appliedRoot = nil
    }

    /// Whether splitting `tab` divides its whole `group` rather than the tab's content. The
    /// split needs a tab around it only when that tab has something to keep: siblings that must
    /// stay beside the split, a name the user gave it, or a detach link, which returns the whole
    /// split to the tab's placeholder, or claims, which are for
    /// both halves. The single rule behind the split commands, their menu
    /// highlight and named-target panes.
    func splitDividesGroup(_ tab: Tab, in group: TabGroup) -> Bool {
        group.tabs.count == 1 && tab.autoTitle && tab.detachLinkID == nil && tab.claims.isEmpty
    }

    /// Split the tab identified by `tabID`, opening a focused blank pane beside its content:
    /// either its group is divided, or the split is nested inside the tab (see
    /// `splitDividesGroup`). Returns the new pane's group; nil, doing nothing, unless the tab is a
    /// single surface (a subdivided tab is split further via its sub-panes).
    @discardableResult
    func splitTab(id tabID: UUID, in group: TabGroup, orientation: PaneOrientation) -> TabGroup? {
        guard let tab = group.tabs.first(where: { $0.id == tabID }), tab.surface != nil else { return nil }
        if splitDividesGroup(tab, in: group) { return splitGroup(group, orientation: orientation) }
        guard let newGroup = nestSplit(inTab: tabID, of: group, orientation: orientation,
                                       adding: Tab.newTab()) else { return nil }
        activeGroupID = newGroup.id
        return newGroup
    }

    /// Open `newTab` in a pane beside the tab identified by `tabID` — after it, or before it when
    /// `leading` — and return the new pane's group. Follows `splitDividesGroup` like
    /// `splitTab(id:in:orientation:)`, but joins an existing split of the same orientation (see
    /// `insertGroup`). nil unless the tab is a single surface. Used by named-target panes
    /// (`placeNewTab`).
    func openPane(_ newTab: Tab, besideTab tabID: UUID, in group: TabGroup, orientation: PaneOrientation,
                  leading: Bool) -> TabGroup? {
        guard let tab = group.tabs.first(where: { $0.id == tabID }), tab.surface != nil else { return nil }
        guard splitDividesGroup(tab, in: group) else {
            return nestSplit(inTab: tabID, of: group, orientation: orientation, adding: newTab, leading: leading)
        }
        let newGroup = TabGroup(tabs: [newTab])
        insertGroup(newGroup, beside: group, orientation: orientation, leading: leading)
        return newGroup
    }

    /// Subdivide the tab identified by `tabID` into a split inside that one tab: its current
    /// surface moves (live, no reload) into one sub-pane, and `newTab` fills a pane beside it
    /// — after it, or before it when `leading`. Returns the new pane's group; nil unless the
    /// tab is a single surface.
    private func nestSplit(inTab tabID: UUID, of group: TabGroup, orientation: PaneOrientation,
                           adding newTab: Tab, leading: Bool = false) -> TabGroup? {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }),
              case .surface = group.tabs[index].pane else { return nil }
        let tab = group.tabs[index]

        // Child panes start in the default chrome state (top tab bar, default size,
        // visible) rather than inheriting the parent tab's toolbar settings.
        // The content pane adopts the tab's current surface, moved live so nothing reloads:
        // the surface value (and its stable id) moves into the leaf tab, and the store keys
        // the live view by that surface id, so no view transfer is needed. The leaf takes
        // the surface's own state with it (its automatic label, URL bar, suspension); the
        // outer tab becomes the container.
        let contentGroup = TabGroup(tabs: [Tab(carryingSurfaceOf: tab)])
        let newGroup = TabGroup(tabs: [newTab])
        group.tabs[index].becomeContainer(of: .split(SplitNode(
            orientation: orientation,
            children: leading ? [.group(newGroup), .group(contentGroup)] : [.group(contentGroup), .group(newGroup)],
            ratios: nil
        )))

        commitLayoutChange()
        if !tab.autoTitle { pullAutoTitle(forSurface: tab.surfaceID) }
        sessionLog("WindowController: split tab \(tab.title) \(orientation)")
        return newGroup
    }

    /// The single-tab group that "Wrap in Group" inserts around a container `content` (a group
    /// or a split) — by `wrapGroup`, `wrapSplit`, and `wrapTab` for a tab holding a layout. The
    /// wrapper leaf takes the default container title; a wrapped bare surface instead moves
    /// its automatic label down to the leaf.
    private func groupWrapper(around content: PaneNode) -> TabGroup {
        TabGroup(tabs: [Tab(title: PaneBuilder.defaultContainerTitle, pane: content)])
    }

    /// Wrap a tab's content into a nested group holding one tab, giving the tab its own
    /// inner tab bar so more tabs can be added inside it. A surface (with its stable id) or
    /// a layout moves live into the wrapper's leaf tab — the store keys views by surface id,
    /// so nothing reloads. The tab-menu twin of `wrapGroup`; both wrap their target in a new
    /// single-tab "Group". Returns that group; nil when the tab isn't in `group`.
    @discardableResult
    func wrapTab(id tabID: UUID, in group: TabGroup) -> TabGroup? {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return nil }
        let tab = group.tabs[index]
        let inner: TabGroup

        if case .surface = tab.pane {
            // The inner leaf holds the surface, so it takes the surface's own state with it
            // (its automatic label, URL bar, suspension) and the outer tab becomes the container
            // holding the group. Mirrors `nestSplit`, where child A adopts the surface.
            inner = TabGroup(tabs: [Tab(carryingSurfaceOf: tab)])
            group.tabs[index].becomeContainer(of: .group(inner))
            activeGroupID = inner.id
        } else {
            // A container tab keeps its title and state; only its layout moves down a level.
            // Focus stays in whichever group inside the layout had it.
            inner = groupWrapper(around: tab.pane)
            group.tabs[index].pane = .group(inner)
        }

        commitLayoutChange()
        if !tab.autoTitle { pullAutoTitle(forSurface: tab.surfaceID) }
        sessionLog("WindowController: wrapped tab \(tab.title) in a group")
        return inner
    }

    /// Wrap `group` (an entire tiled group) into a new outer group holding a single tab
    /// whose content is `group`, giving it an enclosing tab bar so sibling tabs can be
    /// added at the outer level. The group node is replaced in place wherever it lives —
    /// window root, split child, or a subdivided tab's own pane. The original group (and
    /// its live surfaces) is untouched; only its position in the tree changes, so nothing
    /// reloads. Focus stays in the original group. Returns the outer group.
    @discardableResult
    func wrapGroup(_ group: TabGroup) -> TabGroup? {
        let wrapper = groupWrapper(around: .group(group))
        guard replaceGroupNode(group, with: .group(wrapper)) else { return nil }

        activeGroupID = group.id
        commitLayoutChange()
        sessionLog("WindowController: wrapped group in a higher-level group")
        return wrapper
    }

    /// Wrap a whole `split` into a new group holding a single tab whose content is the split, so
    /// tabs can be added beside it. The split counterpart of `wrapGroup`: the node is replaced in
    /// place, nothing reloads, and focus stays in the pane that has it. Returns the new group.
    @discardableResult
    func wrapSplit(_ split: SplitNode) -> TabGroup? {
        let group = groupWrapper(around: .split(split))
        let wrapper = PaneNode.group(group)
        if case .split(let root) = rootPane, root === split {
            rootPane = wrapper
        } else if let (parent, index) = findParentSplit(ofNode: split.id, in: rootPane) {
            parent.children[index] = wrapper
        } else if let (owner, tabIndex) = findTabOwning(splitID: split.id, in: rootPane) {
            owner.tabs[tabIndex].pane = wrapper
        } else {
            return nil
        }
        commitLayoutChange()
        sessionLog("WindowController: wrapped split in a group")
        return group
    }

    /// Whether `group` is a level that can be removed, leaving its only tab's content in its place:
    /// a split or group fits anywhere, but a surface needs a tab, so it can take the place only of
    /// a group that is itself a tab's content. A group with several tabs, or a lone surface at the
    /// window root or in a split, has to exist. So does one whose tab has a detach link no outer
    /// tab can take over, as losing it would cut the detached content off from its placeholder, or claims
    /// no outer tab can.
    /// The single rule behind Unwrap Group and whether a tab bar can be hidden instead.
    func canUnwrapGroup(_ group: TabGroup) -> Bool {
        guard group.tabs.count == 1, let slot = locateGroup(group) else { return false }
        let tab = group.tabs[0]
        if case .tabPane(let owner, let index) = slot {
            return (tab.detachLinkID == nil || owner.tabs[index].detachLinkID == nil)
                && (tab.claims.isEmpty || owner.tabs[index].claims.isEmpty)
        }
        return tab.surface == nil && tab.detachLinkID == nil && tab.claims.isEmpty
    }

    /// Inverse of `wrapTab`, `wrapGroup` and `wrapSplit`: replace `group` with its sole tab's
    /// content, removing the enclosing group level. The content keeps its live surfaces (keyed by
    /// id); only its position in the tree changes. An outer tab takes over what the removed tab
    /// carried (see `Tab.absorb`); at the window root or in a split there is none, so that tab's
    /// name and style go with it. Returns false, doing nothing, unless `canUnwrapGroup`.
    @discardableResult
    func unwrapGroup(_ group: TabGroup) -> Bool {
        guard canUnwrapGroup(group), let slot = locateGroup(group) else { return false }
        let tab = group.tabs[0]
        let content = tab.pane

        switch slot {
        case .root: setRootPromoting(content)
        case .splitChild(let split, let index): split.children[index] = content
        case .tabPane(let owner, let tabIndex): owner.tabs[tabIndex].absorb(tab)
        }

        // Focus a leaf group of the promoted content — recomputed from the tree, since a
        // root promotion may have folded the content group into `rootGroup`. A surface is shown
        // by the group of the outer tab that took it.
        if case .tabPane(let owner, _) = slot, tab.surface != nil {
            activeGroupID = owner.id
        } else {
            activeGroupID = rootPane.allGroups.first(where: { $0.id == content.allGroups.first?.id })?.id
                ?? rootPane.allGroups.first?.id ?? rootGroup.id
        }
        commitLayoutChange()
        sessionLog("WindowController: unwrapped group")
        return true
    }

    /// Close `group`, giving its space to its neighbors and focusing one of them. A group
    /// that is a tab's own pane has no neighbors, so that tab becomes a New Tab and is
    /// focused instead. No-op for the root group, so a window always keeps one.
    func closeGroup(_ group: TabGroup) {
        let active = group
        guard canCloseGroup(active), let slot = locateGroup(active) else { return }

        // Choose a group to focus after removal.
        let neighborGroup: TabGroup?
        switch slot {
        case .splitChild(let parent, let index):
            let neighborIndex = index > 0 ? index - 1 : 1
            neighborGroup = parent.children.indices.contains(neighborIndex)
                ? firstGroup(in: parent.children[neighborIndex]) : nil
        case .tabPane(let owner, _):
            neighborGroup = owner
        case .root:
            return
        }

        // Detached content in this pane returns to its placeholder instead of being destroyed
        // (mirrors closing the detached window or tab). bringBack removes it from `active`, so
        // the surface-teardown loop below then skips it. A placeholder in this pane just goes
        // away with the pane; reconcileDetachLinks() below dissolves its orphaned content link.
        for tab in active.tabs {
            guard !tab.isDetachedPlaceholder, let link = tab.detachLinkID,
                  Self.findDetachedTab(linkID: link, placeholder: true) != nil else { continue }
            bringBackDetachedContent(linkID: link)
        }

        LayoutSync.shared.flush(active.tabs)

        // Destroy the closed pane's surfaces for good. `closeView` (not `removeView`)
        // tombstones the surface ids so the closing pane rendering one last time during
        // the collapse can't resurrect the just-destroyed terminal/webview.
        for tab in active.tabs { SurfaceRegistry.shared.closeView(for: tab.surfaceID) }

        switch slot {
        case .splitChild(let parent, let index):
            // Remove this pane's slot, then collapse the split if only one child remains,
            // so splitting and then closing returns the tree to its original shape (no
            // degenerate one-child splits left behind).
            parent.removeChild(at: index)
            collapseIfDegenerate(parent)
        case .tabPane(let owner, let tabIndex):
            // The owning tab shows the Browser/Terminal selector in the group's place.
            owner.tabs[tabIndex].adoptSurface(of: Tab.newTab())
            owner.tabs[tabIndex].claims = TabClaims()
            owner.selectedTabID = owner.tabs[tabIndex].id
        case .root:
            break
        }

        // Closing the pane may have removed one half of a detach pair (its placeholder or its
        // detached content); drop the now-dangling link on the surviving counterpart.
        Self.reconcileDetachLinks()

        activeGroupID = (neighborGroup ?? rootPane.allGroups.first ?? rootGroup).id
        commitLayoutChange()
        activatePane(activeGroup)
        sessionLog("WindowController: closed active pane")
    }

    /// Whether `closeGroup` acts on `group`: anything but the window's top-level group, which
    /// the window always keeps.
    func canCloseGroup(_ group: TabGroup) -> Bool {
        guard rootPane.allGroups.count > 1, let slot = locateGroup(group) else { return false }
        if case .root = slot { return false }
        return true
    }

    /// Empty the window down to a single New Tab, closing every pane and tab through the same
    /// paths a user would (`closeGroup`, `closeTab`), so detached content goes back to its
    /// placeholder and surfaces are torn down as usual. The New Tab is added before the old
    /// tabs close, so the group never empties and `closeTab` never takes the window with it.
    func clearAllTabs() {
        // Panes inside a tab close before it does, which mustn't reach its file.
        LayoutSync.shared.letGo(of: self)
        while let pane = rootPane.allGroups.first(where: {
            if case .splitChild? = locateGroup($0) { return true }
            return false
        }) {
            closeGroup(pane)
        }
        guard case .group(let group) = rootPane else { return }
        let closing = group.tabs.map(\.id)
        addTab(to: group)
        for id in closing { closeTab(id: id, in: group) }
        activeGroupID = group.id
        sessionLog("WindowController: cleared all tabs")
    }

    // MARK: - Pane-tree helpers

    /// The split that directly contains `group` as a pane, and the group's index in it; nil for
    /// a group that is the window root or a tab's own pane.
    func splitContaining(_ group: TabGroup) -> (split: SplitNode, index: Int)? {
        findParentSplit(of: group, in: rootPane)
    }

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

    /// The tab (its group + index) whose own `pane` is directly `.group(target)` — a tab
    /// that was subdivided into a single nested group. Mirror of `findTabOwning(splitID:)`
    /// for the in-tab group case.
    private func findTabOwningGroup(_ target: TabGroup, in node: PaneNode) -> (TabGroup, Int)? {
        switch node {
        case .surface:
            return nil
        case .group(let g):
            for (i, tab) in g.tabs.enumerated() {
                if case .group(let inner) = tab.pane, inner === target { return (g, i) }
                if let found = findTabOwningGroup(target, in: tab.pane) { return found }
            }
            return nil
        case .split(let s):
            for child in s.children {
                if let found = findTabOwningGroup(target, in: child) { return found }
            }
            return nil
        }
    }

    /// Whether `group` is a tab's own pane (a container tab hosting a nested group), which
    /// `closeGroup` replaces with a New Tab rather than collapsing into a neighbor.
    func isTabPaneGroup(_ group: TabGroup) -> Bool {
        findTabOwningGroup(group, in: rootPane) != nil
    }

    /// The three places a `.group` node can sit in the tree: the window root, a split
    /// child (at that index), or a subdivided tab's own pane (that group + tab index).
    private enum GroupSlot {
        case root
        case splitChild(SplitNode, Int)
        case tabPane(TabGroup, Int)
    }

    /// Locate where `target`'s `.group` node lives in the tree.
    private func locateGroup(_ target: TabGroup) -> GroupSlot? {
        if case .group(let g) = rootPane, g === target { return .root }
        if let (parent, index) = findParentSplit(of: target, in: rootPane) { return .splitChild(parent, index) }
        if let (owner, tabIndex) = findTabOwningGroup(target, in: rootPane) { return .tabPane(owner, tabIndex) }
        return nil
    }

    /// Replace the `.group(target)` node — wherever it sits in the tree — with
    /// `replacement`, preserving `target` itself (it may be re-hosted inside
    /// `replacement`). Returns whether it was found. The root case swaps in `replacement`
    /// verbatim (used by `wrapGroup`, whose replacement is a fresh wrapper that must stay
    /// the root); promotion that should preserve `rootGroup` uses `setRootPromoting`.
    @discardableResult
    private func replaceGroupNode(_ target: TabGroup, with replacement: PaneNode) -> Bool {
        switch locateGroup(target) {
        case .root: rootPane = replacement
        case .splitChild(let split, let index): split.children[index] = replacement
        case .tabPane(let owner, let tabIndex): owner.tabs[tabIndex].pane = replacement
        case nil: return false
        }
        return true
    }

    /// Install `node` as the window root, but when it's a single group other than the
    /// stable `rootGroup`, fold its tabs into `rootGroup` and root that instead — so a
    /// window that collapses back to one group always uses the canonical `rootGroup`
    /// instance (surfaces are keyed by id, so they survive the fold). Shared by
    /// `collapseIfDegenerate` and `unwrapGroup`.
    private func setRootPromoting(_ node: PaneNode) {
        if case .group(let g) = node, g !== rootGroup {
            rootGroup.tabs = g.tabs
            rootGroup.selectedTabID = g.selectedTabID
            rootGroup.toolbarHidden = g.toolbarHidden
            rootGroup.toolbarStyle = g.toolbarStyle
            rootGroup.toolbarPosition = g.toolbarPosition
            rootGroup.toolbarWidth = g.toolbarWidth
            rootPane = .group(rootGroup)
        } else {
            rootPane = node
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
                // The surface (with its stable id) moves back onto the owning tab via its
                // pane, with its own state; the store keys the live view by surface id, so no
                // transfer needed.
                group.tabs[tabIndex].adoptSurface(of: g.tabs[0])
            } else {
                group.tabs[tabIndex].pane = survivor
            }
            return
        }

        guard let (grandparent, idx) = findParentSplit(ofNode: split.id, in: rootPane) else {
            // `split` is the root. Collapsing to a bare group returns the window to a
            // normal single-pane window rooted on the stable `rootGroup` (see
            // `setRootPromoting`).
            setRootPromoting(survivor)
            return
        }
        // Non-root: replace the degenerate split's slot in its parent with the survivor.
        // The parent's child count is unchanged, so no further collapse can cascade.
        grandparent.children[idx] = survivor
    }

}
