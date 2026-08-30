//
//  LeaderKeyManager.swift
//  Deepscape
//

import Combine
import SwiftUI

struct LeaderAction {
    let name: String
    let isNavigation: Bool
    let exitsCommandMode: Bool
    let handler: (WindowController) -> Void

    init(name: String, isNavigation: Bool = false, exitsCommandMode: Bool = false, handler: @escaping (WindowController) -> Void) {
        self.name = name
        self.isNavigation = isNavigation
        self.exitsCommandMode = exitsCommandMode
        self.handler = handler
    }
}

private class LeaderKeyState: ObservableObject {
    @Published var isSticky = false
}

class LeaderKeyManager {
    static let shared = LeaderKeyManager()

    private var isActive = false
    private var isSticky = false
    private var lastActivationTime: Date?
    private var keyDownMonitor: Any?
    private var flagsMonitor: Any?
    private weak var lastFocusedWindow: NSWindow?
    private weak var togglePrevious: WindowController?
    private weak var toggleCurrent: WindowController?
    private weak var togglePreviousGroup: TabGroup?
    private weak var toggleCurrentGroup: TabGroup?
    private var indicatorPanel: NSPanel?
    private var indicatorState = LeaderKeyState()
    private var highlightPanel: NSPanel?
    private var panePanel: NSPanel?
    private var cursorDotPanel: NSPanel?
    private var bindings: [UInt16: LeaderAction] = [:]
    /// Virtual cursor for spatial navigation — preserves the cross-axis
    /// position from the previous window so retracing a direction returns
    /// to the window you came from.
    var navigationCursor: CGPoint?

    private var leaderModifier: NSEvent.ModifierFlags {
        switch AppSettings.shared.leaderKeyModifier.stringValue {
        case "command": return .command
        case "control": return .control
        default: return .option
        }
    }

    private init() {
        registerDefaultBindings()
        registerSpatialNavigationBindings()
        registerSequentialNavigationBindings()
    }

    func registerBinding(keyCode: UInt16, action: LeaderAction) {
        bindings[keyCode] = action
    }

    func updateFocusedWindow(_ window: NSWindow) {
        lastFocusedWindow = window
        if isActive && AppSettings.shared.highlightWhenNavigating.boolValue {
            showWindowHighlight(for: window)
            if AppSettings.shared.showNavigationCursor.boolValue {
                showCursorDot()
            }
        }
    }

    // MARK: - Pane targets (panes navigate like windows)

    /// A navigable pane: a leaf tab group with its on-screen frame. A non-split
    /// window contributes one target (≈ the window); a split window contributes one
    /// per pane.
    struct PaneTarget {
        let controller: WindowController
        let group: TabGroup
        let frame: CGRect
        var window: NSWindow? { controller.window }
        var isMultiPane: Bool { controller.visibleLeafGroups.count > 1 }
    }

    /// All navigable panes across all focusable, visible windows on the active space.
    func paneTargets() -> [PaneTarget] {
        var targets: [PaneTarget] = []
        for controller in WindowController.allControllers {
            guard controller.focusable,
                  let window = controller.window,
                  window.isOnActiveSpace,
                  !window.isMiniaturized,
                  window.isVisible else { continue }
            for group in controller.visibleLeafGroups {
                // Convert the pane's window-relative frame to screen coords using the
                // window's CURRENT position, so it's correct even after a window move.
                let frame = group.frameInWindow != .zero
                    ? window.convertToScreen(group.frameInWindow)
                    : window.frame
                targets.append(PaneTarget(controller: controller, group: group, frame: frame))
            }
        }
        return targets
    }

    /// The pane the user is currently in (active group of the key window).
    func currentPaneTarget() -> PaneTarget? {
        guard let window = NSApp.keyWindow,
              let controller = WindowController.allControllers.first(where: { $0.window === window }) else {
            return nil
        }
        let group = controller.activeGroup
        let targets = paneTargets()
        return targets.first { $0.group === group }
            ?? targets.first { $0.controller === controller }
    }

    /// Focus a pane target: raise its window, make it the active pane, focus its
    /// surface, and show a navigation highlight. A multi-pane window shows a border
    /// around the active PANE only (no window border); a single-pane window shows
    /// the window border as usual.
    func focusPaneTarget(_ target: PaneTarget) {
        guard let window = target.window else { return }
        if window !== NSApp.keyWindow {
            window.makeKeyAndOrderFront(nil)
        }
        target.controller.activatePane(target.group)
        lastFocusedWindow = window
        recordActivePane(target.group)

        guard isActive && AppSettings.shared.highlightWhenNavigating.boolValue else { return }
        if target.isMultiPane {
            hideWindowHighlight()
            showPaneHighlight(frame: target.frame, windowFrame: window.frame)
        } else {
            hidePaneHighlight()
            showWindowHighlight(for: window)
        }
        if AppSettings.shared.showNavigationCursor.boolValue {
            showCursorDot()
        }
    }

    private func hideAllHighlights() {
        hideWindowHighlight()
        hidePaneHighlight()
    }

    /// Track the two most recently activated panes for `\` toggle-to-previous.
    private func recordActivePane(_ group: TabGroup) {
        if group !== toggleCurrentGroup {
            togglePreviousGroup = toggleCurrentGroup
            toggleCurrentGroup = group
        }
    }

    /// Toggle focus to the previously active pane; falls back to window-level toggle
    /// when there's no valid previous pane.
    func toggleToPreviousPane() {
        if let prev = togglePreviousGroup,
           let target = paneTargets().first(where: { $0.group === prev }) {
            focusPaneTarget(target)
            return
        }
        toggleToPreviousWindow()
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

        // / → content context menu
        bindings[44] = LeaderAction(name: "contentContextMenu", exitsCommandMode: true) { controller in
            controller.showContentContextMenu()
        }

        // ' → toolbar menu
        bindings[39] = LeaderAction(name: "toolbarMenu", exitsCommandMode: true) { controller in
            controller.showToolbarMenu()
        }

        // Tab / Shift+Tab → cycle tabs
        bindings[48] = LeaderAction(name: "cycleTab") { controller in
            if NSEvent.modifierFlags.contains(.shift) {
                controller.selectPreviousTab()
            } else {
                controller.selectNextTab()
            }
        }

        // - → split the active tab's content into a stacked (vertical) arrangement
        bindings[27] = LeaderAction(name: "splitVertical") { controller in
            controller.splitActiveTab(.vertical)
        }

        // x → close the active pane
        bindings[7] = LeaderAction(name: "closePane") { controller in
            controller.closeActivePane()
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
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let self, !self.isActive,
                  let window = notification.object as? NSWindow,
                  let controller = WindowController.allControllers.first(where: { $0.window === window }),
                  controller.focusable else { return }
            if controller !== self.toggleCurrent {
                self.togglePrevious = self.toggleCurrent
                self.toggleCurrent = controller
            }
            self.recordActivePane(controller.activeGroup)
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

        // Active — Esc pressed
        if event.keyCode == 53 {
            if isSticky {
                deactivate()
                return nil
            }
            // Normal mode: double-tap within 200ms enters sticky mode
            if let activation = lastActivationTime,
               Date().timeIntervalSince(activation) < 0.2 {
                enterStickyMode()
                return nil
            }
            deactivate()
            return nil
        }

        // Active — check for mapped action
        if let action = bindings[event.keyCode] {
            if !action.isNavigation {
                hideAllHighlights()
            }
            if action.exitsCommandMode {
                deactivate()
            }
            if let controller = targetController() {
                debugLog("LeaderKeyManager: executing \(action.name)")
                action.handler(controller)
            }
            // Stay active if sticky, or if leader modifier is still held
            if !action.exitsCommandMode && !isSticky && !event.modifierFlags.contains(leaderModifier) {
                deactivate()
            }
            return nil
        }

        // Active — unmapped key, consume and stay active
        return nil
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        guard isActive, !isSticky else { return }
        // Deactivate when leader modifier is released (non-sticky only)
        if !event.modifierFlags.contains(leaderModifier) {
            deactivate()
        }
    }

    // MARK: - State

    private func activate() {
        isActive = true
        isSticky = false
        indicatorState.isSticky = false
        lastActivationTime = Date()
        lastFocusedWindow = NSApp.keyWindow
        if let target = currentPaneTarget() {
            navigationCursor = CGPoint(x: target.frame.midX, y: target.frame.midY)
            recordActivePane(target.group)
        } else if let window = lastFocusedWindow {
            navigationCursor = CGPoint(x: window.frame.midX, y: window.frame.midY)
        }
        showIndicator()
        debugLog("LeaderKeyManager: activated")
    }

    private func enterStickyMode() {
        isSticky = true
        indicatorState.isSticky = true
        debugLog("LeaderKeyManager: sticky mode enabled")
    }

    private func deactivate() {
        if let current = lastFocusedWindow,
           let controller = WindowController.allControllers.first(where: { $0.window === current }),
           controller.focusable,
           controller !== toggleCurrent {
            togglePrevious = toggleCurrent
            toggleCurrent = controller
        }
        isActive = false
        isSticky = false
        indicatorState.isSticky = false
        lastActivationTime = nil
        navigationCursor = nil
        hideIndicator()
        hideAllHighlights()
        debugLog("LeaderKeyManager: deactivated")
    }

    func toggleToPreviousWindow() {
        guard let previous = togglePrevious,
              previous.focusable,
              let window = previous.window,
              window.isOnActiveSpace,
              window.isVisible,
              !window.isMiniaturized else { return }
        window.makeKeyAndOrderFront(nil)
        togglePrevious = toggleCurrent
        toggleCurrent = previous
        updateFocusedWindow(window)
        debugLog("LeaderKeyManager: toggled to window \(window.windowNumber)")
    }

    private func targetController() -> WindowController? {
        if let window = lastFocusedWindow,
           let controller = WindowController.allControllers.first(where: { $0.window === window }) {
            return controller
        }
        return WindowController.allControllers.first
    }

    // MARK: - Window Highlight

    private func showWindowHighlight(for window: NSWindow) {
        let borderWidth: CGFloat = 3
        let cornerRadius: CGFloat = 16
        let frame = window.frame

        if highlightPanel == nil {
            let panel = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .transient]
            panel.hasShadow = false

            let hostingView = NSHostingView(rootView: WindowHighlightView(
                cornerRadius: cornerRadius,
                borderWidth: borderWidth
            ))
            panel.contentView = hostingView

            highlightPanel = panel
        }

        highlightPanel?.setFrame(frame, display: true)
        highlightPanel?.alphaValue = 1
        highlightPanel?.orderFront(nil)
    }

    private func hideWindowHighlight() {
        guard let panel = highlightPanel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
        hideCursorDot()
    }

    // MARK: - Pane Highlight

    private func showPaneHighlight(frame: CGRect, windowFrame: CGRect) {
        let borderWidth: CGFloat = 3
        let radii: RectangleCornerRadii
        if AppSettings.shared.roundedPaneCorners.boolValue {
            // Panes are rounded on every corner — match that radius all around so the
            // highlight hugs the rounded pane, including at interior (divider) corners.
            let r = PaneView.paneCornerRadius
            radii = RectangleCornerRadii(topLeading: r, bottomLeading: r, bottomTrailing: r, topTrailing: r)
        } else {
            // Square panes: corners that coincide with the window's corners get the
            // window's radius; interior corners (meeting a divider) stay square.
            let windowRadius: CGFloat = 16
            let tol: CGFloat = 2
            func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= tol }
            let atLeft = near(frame.minX, windowFrame.minX)
            let atRight = near(frame.maxX, windowFrame.maxX)
            let atTop = near(frame.maxY, windowFrame.maxY)     // screen y-up: top = maxY
            let atBottom = near(frame.minY, windowFrame.minY)
            radii = RectangleCornerRadii(
                topLeading: atTop && atLeft ? windowRadius : 0,
                bottomLeading: atBottom && atLeft ? windowRadius : 0,
                bottomTrailing: atBottom && atRight ? windowRadius : 0,
                topTrailing: atTop && atRight ? windowRadius : 0
            )
        }
        let view = PaneHighlightView(radii: radii, borderWidth: borderWidth)

        if panePanel == nil {
            let panel = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            // Above the window highlight so the pane border reads on top of it.
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .transient]
            panel.hasShadow = false
            panePanel = panel
        }

        // Rebuild the content each time — the per-corner radii change per pane.
        panePanel?.contentView = NSHostingView(rootView: view)
        panePanel?.setFrame(frame, display: true)
        panePanel?.alphaValue = 1
        panePanel?.orderFront(nil)
    }

    private func hidePaneHighlight() {
        guard let panel = panePanel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }

    // MARK: - Cursor Dot

    private func showCursorDot() {
        guard let cursor = navigationCursor else { return }
        let dotSize: CGFloat = 8

        if cursorDotPanel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: dotSize, height: dotSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .transient]
            panel.hasShadow = false

            let hostingView = NSHostingView(rootView: CursorDotView(size: dotSize))
            panel.contentView = hostingView

            cursorDotPanel = panel
        }

        let origin = NSPoint(x: cursor.x - dotSize / 2, y: cursor.y - dotSize / 2)
        cursorDotPanel?.setFrameOrigin(origin)
        cursorDotPanel?.alphaValue = 1
        cursorDotPanel?.orderFront(nil)
    }

    private func hideCursorDot() {
        guard let panel = cursorDotPanel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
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

            let hostingView = NSHostingView(rootView: LeaderIndicatorView(state: indicatorState))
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
    @ObservedObject var state: LeaderKeyState

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.85))
            Image(systemName: "circle.tophalf.filled")
                .font(.system(size: state.isSticky ? 42 : 32))
                .foregroundStyle(.white.opacity(state.isSticky ? 1 : 0.6))
        }
        .frame(width: 64, height: 64)
        .animation(.linear(duration: 0.15), value: state.isSticky)
    }
}

// MARK: - Window Highlight View

private struct WindowHighlightView: View {
    let cornerRadius: CGFloat
    let borderWidth: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(Color.black, lineWidth: borderWidth * 2)
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(AppSettings.shared.themeColor("colors.selectionBg"), lineWidth: borderWidth)
        }
    }
}

// MARK: - Pane Highlight View

/// Like `WindowHighlightView`, but with independent per-corner radii so the pane
/// border can match the window's rounded corners where they coincide and stay
/// square at interior (divider) corners.
private struct PaneHighlightView: View {
    let radii: RectangleCornerRadii
    let borderWidth: CGFloat

    var body: some View {
        ZStack {
            UnevenRoundedRectangle(cornerRadii: radii)
                .strokeBorder(Color.black, lineWidth: borderWidth * 2)
            UnevenRoundedRectangle(cornerRadii: radii)
                .strokeBorder(AppSettings.shared.themeColor("colors.selectionBg"), lineWidth: borderWidth)
        }
    }
}

// MARK: - Cursor Dot View

private struct CursorDotView: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black)
                .frame(width: size * 2, height: size * 2)
            Circle()
                .fill(AppSettings.shared.themeColor("colors.selectionBg"))
                .frame(width: size, height: size)
        }
    }
}
