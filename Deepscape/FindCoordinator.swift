//
//  FindCoordinator.swift
//  Deepscape
//

import SwiftUI

/// Owns the per-tab find-bar state and drives the find/search operations on the
/// shared `TabViewStore`. One instance per window, held as `@State` in ContentView.
@Observable
final class FindCoordinator {
    struct State {
        var visible = false
        var query = ""
        var matchInfo: String?
        var focusToken = UUID()
    }

    /// Find state keyed by tab id. Observed by the find-bar overlay.
    var states: [UUID: State] = [:]

    @ObservationIgnored private weak var windowController: WindowController?
    @ObservationIgnored private var store: TabViewStore?

    /// Wire up the store/window references and the match-info callback. Call once
    /// per layout (from ContentView.onAppear), like the other store callbacks.
    func configure(windowController: WindowController, store: TabViewStore) {
        self.windowController = windowController
        self.store = store
        store.onSearchMatchInfo = { [weak self] surfaceID, info in
            // The store speaks surface ids; the find bar is keyed by tab id. Map back
            // through the current tabs (a surface belongs to exactly one tab).
            guard let self, let tabID = self.windowController?.tabID(forSurface: surfaceID) else { return }
            self.states[tabID]?.matchInfo = info
        }
    }

    func isVisible(_ tabID: UUID?) -> Bool {
        guard let tabID else { return false }
        return states[tabID]?.visible == true
    }

    func show(for tab: Tab) {
        let tabID = tab.id
        if states[tabID] == nil {
            states[tabID] = State()
        }
        states[tabID]?.visible = true
        states[tabID]?.focusToken = UUID()
        windowController?.isFindBarVisible = true
        store?.startSearch(for: tab)
        if let query = states[tabID]?.query, !query.isEmpty {
            store?.updateSearchQuery(for: tab, query: query)
        }
    }

    func dismiss(for tabID: UUID) {
        states[tabID]?.visible = false
        windowController?.isFindBarVisible = false
        if let tab = windowController?.tabs.first(where: { $0.id == tabID }) {
            store?.endSearch(for: tab)
            store?.focusView(for: tab.surfaceID)
        }
    }

    /// Handle a `FindCommand` routed for the currently selected tab.
    func handle(_ command: FindCommand, selectedTab tab: Tab) {
        let tabID = tab.id
        switch command.kind {
        case .show:
            show(for: tab)
        case .next:
            store?.findNext(for: tab, query: states[tabID]?.query ?? "")
        case .previous:
            store?.findPrevious(for: tab, query: states[tabID]?.query ?? "")
        case .useSelection:
            store?.useSelectionForFind(for: tab) { [weak self] text in
                guard let self, let text, !text.isEmpty else { return }
                self.show(for: tab)
                self.states[tabID]?.query = text
                self.store?.updateSearchQuery(for: tab, query: text)
            }
        case .dismiss:
            dismiss(for: tabID)
        }
    }

    /// Record a find-field edit and push it into the store. Driven by the field's
    /// binding rather than by observing the selected tab's query: that value also
    /// changes on a tab switch, which would re-run the search (and re-highlight
    /// matches) in a tab whose find bar was dismissed.
    ///
    /// A write that leaves the query as it is changes nothing: Return in the field writes its
    /// text back through the binding alongside `onSubmit`, and restarting the search there would
    /// undo the step to the next match.
    func setQuery(_ query: String, for tab: Tab) {
        guard states[tab.id]?.query != query else { return }
        states[tab.id]?.query = query
        store?.updateSearchQuery(for: tab, query: query)
    }

    /// Drop find state for tabs that no longer exist.
    func prune(validIDs: Set<UUID>) {
        for id in states.keys where !validIDs.contains(id) {
            states[id] = nil
        }
    }
}
