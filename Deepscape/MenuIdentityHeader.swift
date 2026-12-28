//
//  MenuIdentityHeader.swift
//  Deepscape
//
//  Single source of truth for the identity header shown at the top of every
//  window / pane / tab context menu — and their "Current pane" / "Current tab"
//  submenu twins in the window menu. Each menu is assembled by two parallel
//  paths (the direct right-click menu and the window-menu submenu), so the
//  header text and its layout live here to keep those paths from drifting.
//

import AppKit

/// The identity header text for each level of context menu.
enum MenuIdentity {
    static func tab(_ tab: Tab) -> String { "Tab: \(tab.title.truncated(to: 30))" }
    static let group = "Group"
    static let split = "Split"
    static func window(_ label: String) -> String { "Window: \(label)" }
}

extension String {
    /// Truncate to at most `limit` characters, appending an ellipsis when trimmed.
    func truncated(to limit: Int) -> String {
        count > limit ? prefix(limit) + "…" : self
    }
}

extension NSMenu {
    /// Prepend the standard identity header — a section header followed by a separator —
    /// used across the window / pane / tab context menus.
    func addIdentityHeader(_ title: String) {
        addItem(.sectionHeader(title: title))
        addItem(.separator())
    }
}
