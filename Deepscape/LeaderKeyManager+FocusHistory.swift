//
//  LeaderKeyManager+FocusHistory.swift
//  Deepscape
//
//  Leader+Backspace "toggle to previous tab": bounces focus between the two most recently
//  focused tabs. The history itself lives in the isolated `FocusHistoryTracker`
//  (`focusHistory`); this file owns the key binding and the navigation — locating the tab,
//  revealing its pane, raising its window, and drawing the highlight.
//

import AppKit

extension LeaderKeyManager {
    func registerFocusHistoryCommands() {
        // Backspace → toggle between the two most recently focused tabs (across panes and
        // windows, reselecting the exact tab that was focused in each)
        registerCommand("focus.togglePrevious") { [weak self] _ in
            self?.toggleToPreviousTab()
        }
    }

    /// Toggle focus to the previously focused tab — revealing its pane (and any ancestor
    /// tabs on the path to it) and raising its window. Repeated presses ping-pong: the
    /// explicit record here swaps the tracker's two slots, so the next press returns to
    /// where you were. Falls back to the window-level toggle when the tab no longer exists.
    func toggleToPreviousTab() {
        guard let prev = focusHistory.previousTabID,
              let (controller, group) = locateTab(prev) else {
            toggleToPreviousWindow()
            return
        }
        // A sheet up on that window blocks its panes, so land on the sheet instead.
        if let window = controller.window, window.attachedSheet != nil {
            let sheet = Self.frontmostSheet(of: window)
            if let target = paneTargets().first(where: { $0.window === sheet }) {
                focusPaneTarget(target)
            }
            return
        }
        controller.revealGroup(group, selectTab: prev)
        focusHistory.record(prev)
        // Match the other navigation bindings: draw the pane/window highlight on the target.
        if let target = paneTargets().first(where: { $0.group === group }) {
            showHighlight(for: target)
        }
    }

    /// The controller and pane group holding the tab with `tabID`, across every window's
    /// pane tree; nil if the tab has since closed.
    private func locateTab(_ tabID: UUID) -> (WindowController, TabGroup)? {
        for controller in WindowController.allControllers {
            if let group = controller.rootPane.allGroups.first(where: { group in
                group.tabs.contains { $0.id == tabID }
            }) {
                return (controller, group)
            }
        }
        return nil
    }
}
