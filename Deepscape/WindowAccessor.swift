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
        WindowAccessorView(menuManager: menuManager)
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private class WindowAccessorView: NSView {
    let menuManager: ToolbarMenuManager
    private var installed = false

    init(menuManager: ToolbarMenuManager) {
        self.menuManager = menuManager
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, !installed else { return }
        installed = true
        menuManager.install(on: window)
        if var pending = ConfigSyncManager.shared.claimNextPendingConfig() {
            ConfigSyncManager.shared.applyDefaultWindowFrame(to: &pending.config)
            menuManager.configPath = pending.configPath
            menuManager.apply(pending.config)
        } else {
            var config = WindowConfig()
            ConfigSyncManager.shared.applyDefaultWindowFrame(to: &config)
            menuManager.apply(config)
        }
    }
}
