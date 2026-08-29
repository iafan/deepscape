//
//  WindowController+TabContextMenu.swift
//  Deepscape
//
//  Window-level tab operations and context menu. These now forward to the
//  group-scoped implementations in `WindowController+PaneTabMenu`, acting on the
//  active pane group — so there is a single implementation shared by the window's
//  tab bar and split-pane tab bars (no drift). The only window-specific behavior
//  is closing the window when its last tab is closed.
//

import AppKit

extension WindowController {
    func reloadTab(id tabID: UUID) {
        reloadTab(id: tabID, in: activeGroup)
    }

    func editTab(id tabID: UUID) {
        editTab(id: tabID, in: activeGroup)
    }

    func closeTab(id tabID: UUID) {
        let group = activeGroup
        closeTab(id: tabID, in: group)
        // A non-split window closes when its last tab is gone (legacy behavior).
        if group.tabs.isEmpty && rootIsStableGroup {
            window?.close()
        }
    }

    func buildTabMenu(for tab: Tab) -> NSMenu {
        buildPaneTabMenu(for: tab, in: activeGroup)
    }

    func showTabContextMenu(tabIndex: Int, from view: NSView, event: NSEvent) {
        showPaneTabContextMenu(group: activeGroup, tabIndex: tabIndex, from: view, event: event)
    }
}
