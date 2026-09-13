//
//  LeaderKeyManager+SequentialNavigation.swift
//  Deepscape
//

import Cocoa

extension LeaderKeyManager {
    func registerSequentialNavigationBindings() {
        // [ → previous tab in the active window's tab bar
        registerBinding(keyCode: 33, action: LeaderAction(name: "previousTab", isNavigation: true) { controller in
            controller.selectPreviousTab()
        })

        // ] → next tab in the active window's tab bar
        registerBinding(keyCode: 30, action: LeaderAction(name: "nextTab", isNavigation: true) { controller in
            controller.selectNextTab()
        })

        // \ → split the active tab's content into a side-by-side (horizontal) arrangement
        registerBinding(keyCode: 42, action: LeaderAction(name: "splitHorizontal") { controller in
            controller.splitActiveTab(.horizontal)
        })
    }
}
