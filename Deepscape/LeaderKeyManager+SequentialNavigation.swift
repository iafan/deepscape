//
//  LeaderKeyManager+SequentialNavigation.swift
//  Deepscape
//

import Cocoa

extension LeaderKeyManager {
    func registerSequentialNavigationCommands() {
        // Split the active tab's content into a side-by-side (horizontal) arrangement.
        // (`[`/`]` bind to the shared `tab.previous`/`tab.next` commands from the keymap.)
        registerCommand("split.horizontal") { controller in
            controller.splitActiveTab(.horizontal)
        }
    }
}
