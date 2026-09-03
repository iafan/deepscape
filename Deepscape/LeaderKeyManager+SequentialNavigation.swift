//
//  LeaderKeyManager+SequentialNavigation.swift
//  Deepscape
//

import Cocoa

extension LeaderKeyManager {
    func registerSequentialNavigationBindings() {
        // [ → previous pane in order
        registerBinding(keyCode: 33, action: LeaderAction(name: "cyclePrevious", isNavigation: true) { [weak self] _ in
            self?.cyclePane(forward: false)
        })

        // ] → next pane in order
        registerBinding(keyCode: 30, action: LeaderAction(name: "cycleNext", isNavigation: true) { [weak self] _ in
            self?.cyclePane(forward: true)
        })

        // \ → split the active tab's content into a side-by-side (horizontal) arrangement
        registerBinding(keyCode: 42, action: LeaderAction(name: "splitHorizontal") { controller in
            controller.splitActiveTab(.horizontal)
        })

        // Backspace → toggle between the two most recently focused panes
        registerBinding(keyCode: 51, action: LeaderAction(name: "togglePrevious", isNavigation: true) { [weak self] _ in
            self?.toggleToPreviousPane()
        })
    }

    private func cyclePane(forward: Bool) {
        let targets = paneTargets().sorted { a, b in
            // Top-to-bottom (highest maxY first = top edge in macOS coords), then
            // left-to-right, then window number as a stable tiebreaker.
            if a.frame.maxY != b.frame.maxY { return a.frame.maxY > b.frame.maxY }
            if a.frame.minX != b.frame.minX { return a.frame.minX < b.frame.minX }
            return (a.window?.windowNumber ?? 0) < (b.window?.windowNumber ?? 0)
        }

        guard targets.count > 1 else { return }

        let current = currentPaneTarget()
        let currentIndex = current.flatMap { cur in targets.firstIndex { $0.isSameTarget(as: cur) } } ?? 0
        let nextIndex = forward
            ? (currentIndex + 1) % targets.count
            : (currentIndex - 1 + targets.count) % targets.count

        let target = targets[nextIndex]
        navigationCursor = CGPoint(x: target.frame.midX, y: target.frame.midY)
        focusPaneTarget(target)
        debugLog("LeaderKeyManager: cycled \(forward ? "next" : "previous") to pane in window \(target.window?.windowNumber ?? -1)")
    }
}
