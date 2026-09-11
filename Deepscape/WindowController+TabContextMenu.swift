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

    func suspendTab(id tabID: UUID) {
        suspendTab(id: tabID, in: activeGroup)
    }

    func editTab(id tabID: UUID) {
        editTab(id: tabID, in: activeGroup)
    }

    func closeTab(id tabID: UUID) {
        // Closing the last tab no longer empties (or closes) the window: closeTab replaces
        // it with a fresh New Tab, so a group is never left without tabs. The window is
        // closed via the window controls (red button / Cmd+Shift+W), not by closing tabs.
        closeTab(id: tabID, in: activeGroup)
    }

    func buildTabMenu(for tab: Tab) -> NSMenu {
        buildPaneTabMenu(for: tab, in: activeGroup)
    }
}
