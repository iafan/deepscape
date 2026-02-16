//
//  WindowManager.swift
//  Deepscape
//

import SwiftUI

class WindowManager {
    static let shared = WindowManager()

    private var windows: [NSWindow] = []

    @discardableResult
    func createWindow(config: WindowConfig? = nil, configPath: String? = nil) -> NSWindow {
        let menuManager = ToolbarMenuManager()
        menuManager.configPath = configPath

        let contentView = ContentView(menuManager: menuManager)
        let hostingController = DeepscapeHostingController(menuManager: menuManager, rootView: contentView)

        let window = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = hostingController
        window.setFrameAutosaveName("")
        menuManager.install(on: window)

        var resolvedConfig = config ?? WindowConfig()
        ConfigSyncManager.shared.applyDefaultWindowFrame(to: &resolvedConfig)
        menuManager.apply(resolvedConfig)

        windows.append(window)
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            let w = notification.object as! NSWindow
            let cp = ToolbarMenuManager.allManagers.first(where: { $0.window === w })?.configPath
            debugLog("WindowManager: window closed (configPath=\(cp ?? "nil"))")
            self.windows.removeAll { $0 === w }
        }

        // Show the window invisibly so SwiftUI can complete its initial
        // layout pass (which overrides the frame). Then re-apply the
        // configured frame and reveal.
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async {
            menuManager.applyWindowFrame(resolvedConfig)
            debugLog("WindowManager: deferred frame=\(NSStringFromRect(window.frame))")
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.5
                window.animator().alphaValue = 1
            }
        }

        return window
    }
}

/// Hosting controller that owns the ToolbarMenuManager so it stays alive
/// for the lifetime of the window (ContentView holds it as @ObservedObject,
/// which doesn't own the object).
class DeepscapeHostingController<Content: View>: NSHostingController<Content> {
    let menuManager: ToolbarMenuManager

    init(menuManager: ToolbarMenuManager, rootView: Content) {
        self.menuManager = menuManager
        super.init(rootView: rootView)
        // Prevent NSHostingController from overriding the window frame
        // with its preferred content size during SwiftUI layout passes.
        self.sizingOptions = []
    }

    @MainActor @preconcurrency required dynamic init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
