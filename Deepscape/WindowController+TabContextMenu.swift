//
//  WindowController+TabContextMenu.swift
//  Deepscape
//
//  Window-level tab operations and context menu. These now forward to the
//  group-scoped implementations in `WindowController+PaneTabMenu`, acting on the
//  active pane group — so there is a single implementation shared by the window's
//  tab bar and split-pane tab bars (no drift).
//

import AppKit

extension WindowController {
    func reloadTab(id tabID: UUID) {
        reloadTab(id: tabID, in: activeGroup)
    }

    func reloadFromOriginTab(id tabID: UUID) {
        reloadFromOriginTab(id: tabID, in: activeGroup)
    }

    func recycleTab(id tabID: UUID) {
        recycleTab(id: tabID, in: activeGroup)
    }

    func stopLoadingTab(id tabID: UUID) {
        stopLoadingTab(id: tabID, in: activeGroup)
    }

    /// Whether the active pane's selected tab is a web view with a load in flight.
    var selectedTabIsLoading: Bool {
        guard let tab = activeGroup.tabs.first(where: { $0.id == selectedTabID }) else { return false }
        return tabViewStore?.isLoading(tab) == true
    }

    func suspendTab(id tabID: UUID) {
        suspendTab(id: tabID, in: activeGroup)
    }

    func editTab(id tabID: UUID) {
        editTab(id: tabID, in: activeGroup)
    }

    func requestCloseTab(id tabID: UUID) {
        requestCloseTab(id: tabID, in: activeGroup)
    }

    func buildTabMenu(for tab: Tab) -> NSMenu {
        buildPaneTabMenu(for: tab, in: activeGroup)
    }
}
