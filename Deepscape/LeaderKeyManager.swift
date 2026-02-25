//
//  LeaderKeyManager.swift
//  Deepscape
//

import SwiftUI

struct LeaderAction {
    let name: String
    let handler: (WindowController) -> Void
}

class LeaderKeyManager {
    static let shared = LeaderKeyManager()

    private var isActive = false
    private var keyDownMonitor: Any?
    private var flagsMonitor: Any?
    private weak var lastFocusedWindow: NSWindow?
    private var indicatorPanel: NSPanel?
    private var bindings: [UInt16: LeaderAction] = [:]

    private var leaderModifier: NSEvent.ModifierFlags {
        switch AppSettings.shared.leaderKeyModifier.stringValue {
        case "command": return .command
        case "control": return .control
        default: return .option
        }
    }

    private init() {
        registerDefaultBindings()
    }

    // MARK: - Bindings

    private func registerDefaultBindings() {
        // Enter → toggle zoom
        bindings[36] = LeaderAction(name: "toggleZoom") { controller in
            controller.toggleZoom()
        }

        // b → new browser window
        bindings[11] = LeaderAction(name: "newBrowserWindow") { _ in
            WindowManager.shared.createBrowserWindow()
        }

        // t → new terminal window
        bindings[17] = LeaderAction(name: "newTerminalWindow") { _ in
            WindowManager.shared.createTerminalWindow()
        }
    }

    // MARK: - Lifecycle

    func start() {
        guard keyDownMonitor == nil else { return }
        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKeyDown(event)
        }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event)
            return event
        }
        debugLog("LeaderKeyManager: started")
    }

    // MARK: - Event Handling

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        let isLeaderCombo = event.keyCode == 53 && event.modifierFlags.contains(leaderModifier)

        if !isActive {
            if isLeaderCombo {
                activate()
                return nil
            }
            return event
        }

        // Active — dismiss on Esc or leader combo
        if event.keyCode == 53 {
            deactivate()
            return nil
        }

        // Active — check for mapped action
        if let action = bindings[event.keyCode] {
            if let controller = targetController() {
                debugLog("LeaderKeyManager: executing \(action.name)")
                action.handler(controller)
            }
            // Stay active if leader modifier is still held, otherwise deactivate
            if !event.modifierFlags.contains(leaderModifier) {
                deactivate()
            }
            return nil
        }

        // Active — unmapped key, consume and stay active
        return nil
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        guard isActive else { return }
        // Deactivate when leader modifier is released
        if !event.modifierFlags.contains(leaderModifier) {
            deactivate()
        }
    }

    // MARK: - State

    private func activate() {
        isActive = true
        lastFocusedWindow = NSApp.keyWindow
        showIndicator()
        debugLog("LeaderKeyManager: activated")
    }

    private func deactivate() {
        isActive = false
        hideIndicator()
        debugLog("LeaderKeyManager: deactivated")
    }

    private func targetController() -> WindowController? {
        if let window = lastFocusedWindow,
           let controller = WindowController.allControllers.first(where: { $0.window === window }) {
            return controller
        }
        return WindowController.allControllers.first
    }

    // MARK: - Indicator

    private func showIndicator() {
        if indicatorPanel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 64, height: 64),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .transient]
            panel.hasShadow = false

            let hostingView = NSHostingView(rootView: LeaderIndicatorView())
            hostingView.frame = panel.contentView!.bounds
            panel.contentView = hostingView

            indicatorPanel = panel
        }

        // Position top-left below menu bar
        if let screen = NSScreen.main {
            let menuBarHeight = screen.frame.height - screen.visibleFrame.height - (screen.visibleFrame.origin.y - screen.frame.origin.y)
            let x = screen.frame.origin.x + 12
            let y = screen.frame.maxY - menuBarHeight - 12 - 64
            indicatorPanel?.setFrameOrigin(NSPoint(x: x, y: y))
        }

        indicatorPanel?.alphaValue = 0
        indicatorPanel?.orderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            indicatorPanel?.animator().alphaValue = 1
        }
    }

    private func hideIndicator() {
        guard let panel = indicatorPanel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }
}

// MARK: - Indicator View

private struct LeaderIndicatorView: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.85))
            Text("􀪗")
                .font(.system(size: 32))
                .foregroundStyle(.white)
        }
        .frame(width: 64, height: 64)
    }
}
