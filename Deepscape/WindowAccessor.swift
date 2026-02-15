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
    private var frameGuard: FrameGuard?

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
        debugLog("viewDidMoveToWindow: initial frame=\(NSStringFromRect(window.frame))")
        window.setFrameAutosaveName("")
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
        debugLog("viewDidMoveToWindow: after apply frame=\(NSStringFromRect(window.frame))")

        // Guard against SwiftUI's scene restoration overriding our frame.
        // The restoration uses in-memory cached data that we can't clear,
        // so we catch any frame change that differs from ours and re-apply.
        frameGuard = FrameGuard(window: window, desiredFrame: window.frame)
    }

    deinit {
        frameGuard?.remove()
    }
}

/// Temporarily observes window move/resize and re-applies the desired frame
/// if something (scene restoration) overrides it. Removes itself once it has
/// intercepted the restoration (move + resize), or after a 2-second timeout.
private class FrameGuard {
    private var resizeToken: NSObjectProtocol?
    private var moveToken: NSObjectProtocol?
    private var active = true
    private var didCorrectMove = false
    private var didCorrectResize = false

    init(window: NSWindow, desiredFrame: NSRect) {
        resizeToken = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: window,
            queue: .main
        ) { [weak self] notification in
            guard let self, self.active else { return }
            let w = notification.object as! NSWindow
            if w.frame != desiredFrame {
                debugLog("frameGuard: resize override \(NSStringFromRect(w.frame)) → restoring \(NSStringFromRect(desiredFrame))")
                w.setFrame(desiredFrame, display: true)
                self.didCorrectResize = true
                self.removeIfDone()
            }
        }

        moveToken = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: window,
            queue: .main
        ) { [weak self] notification in
            guard let self, self.active else { return }
            let w = notification.object as! NSWindow
            if w.frame.origin != desiredFrame.origin {
                debugLog("frameGuard: move override \(NSStringFromRect(w.frame)) → restoring \(NSStringFromRect(desiredFrame))")
                w.setFrame(desiredFrame, display: true)
                self.didCorrectMove = true
                self.removeIfDone()
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.active else { return }
            debugLog("frameGuard: timeout, removing")
            self.remove()
        }
    }

    private func removeIfDone() {
        if didCorrectMove && didCorrectResize {
            debugLog("frameGuard: restoration corrected, removing")
            remove()
        }
    }

    func remove() {
        active = false
        if let token = resizeToken { NotificationCenter.default.removeObserver(token) }
        if let token = moveToken { NotificationCenter.default.removeObserver(token) }
        resizeToken = nil
        moveToken = nil
    }
}
