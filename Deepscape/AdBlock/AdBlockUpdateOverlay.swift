//
//  AdBlockUpdateOverlay.swift
//  Deepscape
//
//  Shown while the ad-block engine performs a slow (cache-miss) recompile of the filter lists.
//  Purely informational — it reports live progress (reading → converting → compiling) and auto-hides
//  when the compile finishes. AdBlockManager shows it only on the cache-miss path, so the fast
//  cache-hit launch never flashes it.
//
//  This is a thin wrapper over the shared `ThemedProgressPanel` (see ThemedProgressPanel.swift),
//  which owns the window styling and theming.
//

import Foundation

@MainActor
final class AdBlockUpdateOverlay {
    static let shared = AdBlockUpdateOverlay()

    private let panel = ThemedProgressPanel()

    private init() {}

    /// Show the overlay. Idempotent — a second call while it's already visible just keeps it up.
    func show() {
        panel.show(title: "Updating ad blocker definitions…")
    }

    /// Update the reported status line and progress (nil = indeterminate).
    func update(status: String, progress: Double?) {
        panel.update(status: status, progress: progress)
    }

    /// Dismiss the overlay if it's showing.
    func hide() {
        panel.hide()
    }
}
