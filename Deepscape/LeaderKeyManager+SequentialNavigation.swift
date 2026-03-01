//
//  LeaderKeyManager+SequentialNavigation.swift
//  Deepscape
//

import Cocoa

extension LeaderKeyManager {
    func registerSequentialNavigationBindings() {
        // [ → previous window in order
        registerBinding(keyCode: 33, action: LeaderAction(name: "cyclePrevious", isNavigation: true) { [weak self] _ in
            self?.cycleWindow(forward: false)
        })

        // ] → next window in order
        registerBinding(keyCode: 30, action: LeaderAction(name: "cycleNext", isNavigation: true) { [weak self] _ in
            self?.cycleWindow(forward: true)
        })

        // \ → toggle between two most recently focused windows
        registerBinding(keyCode: 42, action: LeaderAction(name: "togglePrevious", isNavigation: true) { [weak self] _ in
            self?.toggleToPreviousWindow()
        })
    }

    private func cycleWindow(forward: Bool) {
        let windows = WindowController.allControllers.filter { $0.focusable }.compactMap { $0.window }.filter {
            $0.isOnActiveSpace && !$0.isMiniaturized && $0.isVisible
        }.sorted { a, b in
            // Top-to-bottom (highest maxY first = top edge in macOS coords), then left-to-right, then windowNumber as tiebreaker
            if a.frame.maxY != b.frame.maxY {
                return a.frame.maxY > b.frame.maxY
            }
            if a.frame.origin.x != b.frame.origin.x {
                return a.frame.origin.x < b.frame.origin.x
            }
            return a.windowNumber < b.windowNumber
        }

        guard windows.count > 1 else { return }

        let currentWindow = NSApp.keyWindow
        let currentIndex = windows.firstIndex(where: { $0 === currentWindow }) ?? 0

        let nextIndex: Int
        if forward {
            nextIndex = (currentIndex + 1) % windows.count
        } else {
            nextIndex = (currentIndex - 1 + windows.count) % windows.count
        }

        let target = windows[nextIndex]
        target.makeKeyAndOrderFront(nil)
        updateFocusedWindow(target)
        debugLog("LeaderKeyManager: cycled \(forward ? "next" : "previous") to window \(target.windowNumber)")
    }
}
