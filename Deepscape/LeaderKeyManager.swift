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
    /// Pane-border highlight for the focused pane. Sits above the window highlight; fades
    /// out (navigation isn't a rapid hover). Shared implementation with the context-menu
    /// split preview.
    private let paneOverlay = PaneHighlightOverlay(
        level: NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2),
        fadeOutDuration: 0.1)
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
    /// A navigable rectangle: either a leaf tab group inside a WindowController, or a
    /// standalone auxiliary window (Layout Tree, About, …) that opts in via
    /// `registerAuxiliaryWindow`. Both participate in spatial navigation identically —
    /// only pane-specific behavior (activating a pane, the multi-pane overlay) is gated
    /// on the `.pane` case.
    struct PaneTarget {
        enum Kind {
            case pane(controller: WindowController, group: TabGroup)
            case auxiliary(window: NSWindow)
        }
        let kind: Kind
        let frame: CGRect

        var window: NSWindow? {
            switch kind {
            case .pane(let controller, _): return controller.window
            case .auxiliary(let window): return window
            }
        }
        var group: TabGroup? {
            if case .pane(_, let group) = kind { return group }
            return nil
        }
        var controller: WindowController? {
            if case .pane(let controller, _) = kind { return controller }
            return nil
        }
        /// Only a multi-pane window draws the per-pane overlay; an aux window (no panes)
        /// always uses the plain window border.
        var isMultiPane: Bool {
            if case .pane(let controller, _) = kind { return controller.visibleLeafGroups.count > 1 }
            return false
        }
        /// Identity for excluding the source from the candidate set: same pane group, or
        /// same aux window.
        func isSameTarget(as other: PaneTarget) -> Bool {
            switch (kind, other.kind) {
            case let (.pane(_, g1), .pane(_, g2)): return g1 === g2
            case let (.auxiliary(w1), .auxiliary(w2)): return w1 === w2
            default: return false
            }
        }
    }

    /// Standalone helper windows that opt into spatial navigation. Weakly held so a
    /// released window drops out on its own; `paneTargets` filters by visibility, so no
    /// deregister-on-close is needed. Helper controllers register once at creation.
    private let auxiliaryWindows = NSHashTable<NSWindow>.weakObjects()

    /// Opt a standalone helper window (Layout Tree, About, …) into spatial navigation.
    /// Idempotent — safe to call once when the window is created.
    func registerAuxiliaryWindow(_ window: NSWindow) {
        auxiliaryWindows.add(window)
    }

    /// All navigable targets across all visible windows on the active space: leaf panes
    /// of focusable WindowControllers, plus registered auxiliary windows.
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
                targets.append(PaneTarget(kind: .pane(controller: controller, group: group), frame: frame))
            }
        }
        for window in auxiliaryWindows.allObjects {
            guard window.isOnActiveSpace, !window.isMiniaturized, window.isVisible else { continue }
            targets.append(PaneTarget(kind: .auxiliary(window: window), frame: window.frame))
        }
        return targets
    }

    /// The target the user is currently in: the active pane of the key WindowController,
    /// or the key auxiliary window.
    func currentPaneTarget() -> PaneTarget? {
        guard let window = NSApp.keyWindow else { return nil }
        let targets = paneTargets()
        if let controller = WindowController.allControllers.first(where: { $0.window === window }) {
            let group = controller.activeGroup
            return targets.first { $0.group === group }
                ?? targets.first { $0.controller === controller }
        }
        return targets.first { $0.window === window }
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
        // Pane-specific: activate the pane and remember it for `\` toggle. Aux windows
        // have no panes — raising the window (above) is the whole focus action.
        if case .pane(let controller, let group) = target.kind {
            controller.activatePane(group)
            recordActivePane(group)
        }
        lastFocusedWindow = window
        showHighlight(for: target)
    }

    /// Show the navigation highlight for a pane target: a border around the active
    /// PANE only in a multi-pane window (no window border), or the window border for
    /// a single-pane window.
    private func showHighlight(for target: PaneTarget) {
        guard let window = target.window,
              isActive, AppSettings.shared.highlightWhenNavigating.boolValue else { return }
        if target.isMultiPane {
            hideWindowHighlight()
            paneOverlay.show(screenFrame: target.frame, windowFrame: window.frame)
        } else {
            paneOverlay.hide()
            showWindowHighlight(for: window)
        }
        if AppSettings.shared.showNavigationCursor.boolValue {
            showCursorDot()
        }
    }

    private func hideAllHighlights() {
        hideWindowHighlight()
        paneOverlay.hide()
        // Independent of which highlight was showing: the cursor dot accompanies both
        // the window border and the pane overlay, so hide it here rather than coupling
        // it to hideWindowHighlight (which early-returns in a multi-pane window where
        // only the pane overlay — not the window panel — was ever shown).
        hideCursorDot()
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
        bindings[48] = LeaderAction(name: "cycleTab", isNavigation: true) { controller in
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

        // x → close the active group
        bindings[7] = LeaderAction(name: "closeGroup") { controller in
            controller.closeActiveGroup()
        }

        // z → undo the last layout change (Shift+z → redo). Structural only: restructures
        // the pane tree without navigating or reloading any surface.
        bindings[6] = LeaderAction(name: "undoLayout") { controller in
            if NSEvent.modifierFlags.contains(.shift) {
                controller.redoLayout()
            } else {
                controller.undoLayout()
            }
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
            if let group = target.group { recordActivePane(group) }
            showHighlight(for: target)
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
    }

    // MARK: - Cursor Dot

    private func showCursorDot() {
        guard let cursor = navigationCursor else { return }
        let dotSize: CGFloat = 8

        // Build a fresh panel each time so the dot always picks up the current theme
        // colors (they're resolved here, at show time, not cached in a reused view).
        cursorDotPanel?.orderOut(nil)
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
        panel.contentView = NSHostingView(rootView: CursorDotView(
            size: dotSize,
            outlineColor: AppSettings.shared.themeColor("colors.bg"),
            accentColor: AppSettings.shared.themeColor("colors.selectionBg")))
        cursorDotPanel = panel

        let origin = NSPoint(x: cursor.x - dotSize / 2, y: cursor.y - dotSize / 2)
        panel.setFrameOrigin(origin)
        panel.alphaValue = 1
        panel.orderFront(nil)
    }

    private func hideCursorDot() {
        guard let panel = cursorDotPanel else { return }
        cursorDotPanel = nil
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

// MARK: - Cursor Dot View

private struct CursorDotView: View {
    let size: CGFloat
    let outlineColor: Color
    let accentColor: Color

    var body: some View {
        ZStack {
            Circle()
                .fill(outlineColor)
                .frame(width: size * 2, height: size * 2)
            Circle()
                .fill(accentColor)
                .frame(width: size, height: size)
        }
    }
}
