//
//  WindowAccessor.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

struct WindowAccessor: NSViewRepresentable {
    let menuManager: ToolbarMenuManager

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                menuManager.install(on: window)
                if let pending = ConfigSyncManager.shared.claimNextPendingConfig() {
                    menuManager.configPath = pending.configPath
                    menuManager.apply(pending.config)
                }
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
