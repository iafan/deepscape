//
//  FocusHistoryTracker.swift
//  Deepscape
//
//  Remembers the two most recently focused tabs, for leader+Backspace toggle-to-previous.
//  A tab, not its pane or window — so switching tabs within one pane, panes within a
//  window, or windows entirely all count as focus changes.
//
//  Isolated from LeaderKeyManager: this owns only the history and the subscription that
//  feeds it. The leader manager reads `previousTabID` and drives the actual navigation
//  (revealing the tab, raising its window, drawing the highlight).
//

import Combine
import Foundation

final class FocusHistoryTracker {
    /// The currently focused tab.
    private(set) var focusedTabID: UUID?
    /// The tab focused just before it — the leader+Backspace toggle target.
    private(set) var previousTabID: UUID?

    /// Subscriptions feeding the history: one to the tracked controller's active pane, and
    /// a nested one to that pane's selected tab. `track` rebuilds the pane subscription;
    /// the pane subscription re-points the tab one whenever the active pane changes.
    private var activeGroupCancellable: AnyCancellable?
    private var selectedTabCancellable: AnyCancellable?

    /// Record `tabID` as the currently focused tab, shifting the prior one into the
    /// "previous" slot. No-op when it's already the focused tab, so re-selecting the same
    /// tab or re-keying its window never collapses the two slots into one — which is what
    /// lets repeated toggles ping-pong.
    func record(_ tabID: UUID?) {
        guard let tabID, tabID != focusedTabID else { return }
        previousTabID = focusedTabID
        focusedTabID = tabID
    }

    /// Follow `controller`'s active pane, and through it that pane's selected tab, so every
    /// mouse/keyboard focus move in the key window flows into `record`. Call when the key
    /// window changes (and at startup). `@Published` delivers its current value on
    /// subscription, so this also records the controller's focused tab immediately.
    func track(_ controller: WindowController) {
        activeGroupCancellable = controller.$activeGroupID
            .sink { [weak self, weak controller] activeID in
                guard let self, let controller else { return }
                // Resolve the pane from the delivered id, not `controller.activeGroup`,
                // which still reads the old id during `@Published`'s willSet notification.
                let group = controller.rootPane.allGroups.first { $0.id == activeID }
                    ?? controller.activeGroup
                self.bindSelectedTab(of: group)
            }
    }

    private func bindSelectedTab(of group: TabGroup) {
        selectedTabCancellable = group.$selectedTabID
            .sink { [weak self] selectedID in
                self?.record(selectedID)
            }
    }
}
