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
                } else {
                    let defaults = UserDefaults.standard
                    func pct(_ key: String, fallback: Int = 25) -> DimensionValue {
                        let v = defaults.object(forKey: key) as? Int ?? fallback
                        return .percent(Double(v))
                    }
                    let config = WindowConfig(
                        window: WindowConfig.WindowFrame(
                            x: pct("defaultWindowX", fallback: 25),
                            y: pct("defaultWindowY", fallback: 25),
                            width: pct("defaultWindowWidth", fallback: 50),
                            height: pct("defaultWindowHeight", fallback: 50)
                        )
                    )
                    menuManager.apply(config)
                }
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
