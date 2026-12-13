//
//  LeaderKeyManager.swift
//  Deepscape
//

import Combine
import SwiftUI

private class LeaderKeyState: ObservableObject {
    @Published var isSticky = false
}

class LeaderKeyManager {
    static let shared = LeaderKeyManager()

    private var isActive = false
    private var isSticky = false
    private var lastActivationTime: Date?
    private var keyDownMonitor: Any?
    private var keyUpMonitor: Any?
    private var flagsMonitor: Any?
    private weak var lastFocusedWindow: NSWindow?
    private weak var togglePrevious: WindowController?
    private weak var toggleCurrent: WindowController?
    /// Tracks the two most recently focused tabs for the leader+Backspace toggle. Isolated
    /// tracker; the toggle binding and navigation live in `LeaderKeyManager+FocusHistory`.
    let focusHistory = FocusHistoryTracker()
    private var indicatorPanel: NSPanel?
    private var indicatorState = LeaderKeyState()
    /// Pane-border highlight for navigation — the focused pane in a multi-pane window, or
    /// the whole window in a single-pane one. Fades out (navigation isn't a rapid hover).
    /// Shared implementation with the context-menu split preview.
    private let paneOverlay = PaneHighlightOverlay(
        level: NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2),
        fadeOutDuration: 0.1)
    private var cursorDotPanel: NSPanel?

    /// The behavior registry: command handlers the feature extensions register by id. The
    /// keymap *and* each command's metadata (navigation, exits-command-mode) live in
    /// `keyboard.json`; the builder merges that metadata with these handlers. `layerStack`
    /// is the resolved keymap — leader mode is its base layer, on-demand layers (e.g. the
    /// "shift" layer entered by holding shift) push on top. See `KeyLayer` / `KeyboardConfig`.
    private var commandHandlers: [String: (WindowController) -> Void] = [:]
    /// Capture-command handlers (a layer's modal catch-all, keyed by id), registered by feature
    /// extensions the same way as `commandHandlers`. See `KeyCaptureCommand` / `registerCapture`.
    private var captureHandlers: [String: (WindowController, KeyID) -> Void] = [:]
    private var layerStack = LayerStack()
    /// Recognizes chords among physical `.code` keys before they reach the layer dispatch,
    /// turning a held combo into a single virtual `KeyID.combo` edge. Built once the keymap is
    /// resolved; feeds back into `dispatchKeyDown`/`dispatchKeyUp`.
    private var comboEngine: KeyComboEngine!
    /// Modifier flags at the last `flagsChanged`, so we can derive per-modifier down/up
    /// edges (a modifier is a synthetic key: press enters a held layer, release exits it).
    private var previousModifierFlags: NSEvent.ModifierFlags = []
    /// The modifiers a layer's `keydown` can react to, checked on each edge.
    private static let trackedModifiers: [NSEvent.ModifierFlags] = [.shift, .command, .control, .option]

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
        // Register behavior (commands) first, then wire keys to it from the keymap data.
        // Each feature owns its commands in a `LeaderKeyManager+<Feature>` extension.
        registerDefaultCommands()
        registerSpatialNavigationCommands()
        registerSequentialNavigationCommands()
        registerFocusHistoryCommands()
        registerWindowResizeCommands()
        registerHintNavigationCommands()
        layerStack = KeyboardConfig.buildStack(handlers: commandHandlers, captureHandlers: captureHandlers)
        comboEngine = KeyComboEngine(
            activeCombos: { [weak self] in self?.layerStack.activeCombos() ?? [] },
            term: { [weak self] in self?.layerStack.comboTerm ?? 0.04 },
            dispatchDown: { [weak self] key, leaderHeld in self?.dispatchKeyDown(key, leaderHeld: leaderHeld) },
            dispatchUp: { [weak self] key in self?.dispatchKeyUp(key) })
    }

    /// Register a command's behavior by id. Its keys and metadata come from `keyboard.json`;
    /// this side owns only what the command *does*.
    func registerCommand(_ id: String, handler: @escaping (WindowController) -> Void) {
        commandHandlers[id] = handler
    }

    /// Register a modal capture handler by id (see `KeyCaptureCommand`). A layer names it via
    /// `capture` in `keyboard.json`; this side owns what it does with each key it receives.
    func registerCapture(_ id: String, handler: @escaping (WindowController, KeyID) -> Void) {
        captureHandlers[id] = handler
    }

    /// Switch into an on-demand layer that persists until the leader session ends (entered by a
    /// tap, not a hold) — hint navigation's `n`. See `LayerStack.pushPersistentLayer`.
    func pushPersistentLayer(_ name: String) { runEnter(of: layerStack.pushPersistentLayer(name)) }

    /// Pop the topmost on-demand layer back toward the leader base without running its `cancel`
    /// — a tap-entered gesture completing cleanly (hint navigation, after a target is clicked).
    func popTopLayer() { layerStack.popTopOnDemand() }

    func updateFocusedWindow(_ window: NSWindow) {
        lastFocusedWindow = window
        if isActive && AppSettings.shared.highlightWhenNavigating.boolValue {
            paneOverlay.show(wholeWindow: window, track: true)
            if AppSettings.shared.showNavigationCursor.boolValue {
                showCursorDot()
            }
        }
    }

    // MARK: - Pane targets (panes navigate like windows)

    /// A navigable rectangle with its on-screen frame: either a leaf tab group inside a
    /// WindowController — one per pane, so a non-split window contributes one target
    /// (≈ the window) — or a window navigated as a whole: a standalone auxiliary window
    /// (Layout Tree, About, …) that opts in via `registerAuxiliaryWindow`, or a sheet. Both
    /// kinds participate in spatial navigation identically — only pane-specific behavior
    /// (activating a pane, the multi-pane overlay) is gated on the `.pane` case.
    struct PaneTarget {
        enum Kind {
            case pane(controller: WindowController, group: TabGroup)
            /// A window navigated as a whole. A sheet takes its parent's place: while it's up
            /// the parent's panes can't take focus, so the sheet is that window's only target.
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

    /// The window that holds focus for `window`: its frontmost attached sheet (a sheet can
    /// itself carry a sheet), or `window` itself when none is up.
    static func frontmostSheet(of window: NSWindow) -> NSWindow {
        var front = window
        while let sheet = front.attachedSheet { front = sheet }
        return front
    }

    /// The window `window` is attached to as a sheet (through any chain of sheets), or
    /// `window` itself when it isn't one. The inverse of `frontmostSheet(of:)`.
    static func sheetRoot(of window: NSWindow) -> NSWindow {
        var root = window
        while let parent = root.sheetParent { root = parent }
        return root
    }

    /// The WindowController owning `window`, resolving a sheet to the window it's attached
    /// to — so a leader command run while a sheet is key acts on the sheet's window rather
    /// than an arbitrary one.
    static func controller(owning window: NSWindow) -> WindowController? {
        let root = sheetRoot(of: window)
        return WindowController.allControllers.first { $0.window === root }
    }

    /// All navigable targets across all visible windows on the active space: leaf panes
    /// of focusable WindowControllers, plus registered auxiliary windows. A window with a
    /// sheet up contributes the sheet alone (see `PaneTarget.Kind.auxiliary`).
    func paneTargets() -> [PaneTarget] {
        var targets: [PaneTarget] = []
        for controller in WindowController.allControllers {
            guard controller.focusable,
                  let window = controller.window,
                  window.isOnActiveSpace,
                  !window.isMiniaturized,
                  window.isVisible else { continue }
            if window.attachedSheet != nil {
                let sheet = Self.frontmostSheet(of: window)
                targets.append(PaneTarget(kind: .auxiliary(window: sheet), frame: sheet.frame))
                continue
            }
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
            let front = Self.frontmostSheet(of: window)
            targets.append(PaneTarget(kind: .auxiliary(window: front), frame: front.frame))
        }
        return targets
    }

    /// The target the user is currently in: the active pane of the key WindowController,
    /// or the key auxiliary window or sheet.
    func currentPaneTarget() -> PaneTarget? {
        guard let keyWindow = NSApp.keyWindow else { return nil }
        let window = Self.frontmostSheet(of: keyWindow)
        let targets = paneTargets()
        if let controller = WindowController.allControllers.first(where: { $0.window === window }) {
            let group = controller.activeGroup
            return targets.first { $0.group === group }
                ?? targets.first { $0.controller === controller }
        }
        return targets.first { $0.window === window }
    }

    /// The surface a leader command acts on: the selected tab of the pane leader mode highlights
    /// (`currentPaneTarget`). The window's active group can be a container whose selected tab
    /// holds a split and has no surface of its own (`selectedSurfaceID` is nil) — the root group
    /// that `WindowController`'s fallbacks pick (`rootPane.allGroups.first`) when no pane is
    /// known; the highlight then falls on the window's first leaf pane, and the command follows it
    /// so it acts on the pane the user sees marked.
    func targetSurfaceID(in controller: WindowController) -> UUID? {
        if let target = currentPaneTarget(), target.controller === controller,
           let surfaceID = target.group?.selectedTab?.surfaceID {
            return surfaceID
        }
        return controller.selectedSurfaceID
    }

    /// Focus a pane target: raise its window, make it the active pane, focus its
    /// surface, and show a navigation highlight. A multi-pane window shows a border
    /// around the active PANE only (no window border); a single-pane window shows
    /// the window border as usual.
    func focusPaneTarget(_ target: PaneTarget) {
        guard let window = target.window else { return }
        if window !== NSApp.keyWindow { bringToFront(window) }
        // Pane-specific: activate the pane and remember it for `\` toggle. Aux windows
        // have no panes — raising the window (above) is the whole focus action.
        if case .pane(let controller, let group) = target.kind {
            controller.activatePane(group)
            // Leader-driven focus: the tracker's subscription is bound to the *previous*
            // key window (and, during leader mode, didBecomeKey is suppressed), so record
            // the landed tab here. The no-op-if-unchanged guard absorbs the later rebind.
            focusHistory.record(group.selectedTabID)
        }
        lastFocusedWindow = window
        showHighlight(for: target)
    }

    /// Raise `window` and make it key — or, when a sheet is up on it, raise it and hand its
    /// frontmost sheet key, since the sheet blocks the window. A sheet passed in directly
    /// raises its parent, as a sheet moves with the window it's attached to.
    func bringToFront(_ window: NSWindow) {
        let root = Self.sheetRoot(of: window)
        root.makeKeyAndOrderFront(nil)
        let sheet = Self.frontmostSheet(of: root)
        if sheet !== root { sheet.makeKey() }
    }

    /// Show the navigation highlight for a pane target — a border around the active PANE in a
    /// multi-pane window, or the whole-window border otherwise. Tracked (`track: true`), so the
    /// highlight follows its window if it later resizes or moves (e.g. a leader resize) without
    /// this code, or the resize code, wiring anything up — the overlay re-reads the live pane
    /// geometry itself.
    func showHighlight(for target: PaneTarget) {
        guard let window = target.window,
              isActive, AppSettings.shared.highlightWhenNavigating.boolValue else { return }
        if target.isMultiPane, let group = target.group {
            paneOverlay.show(group: group, in: window, track: true)
        } else {
            paneOverlay.show(wholeWindow: window, track: true)
        }
        if AppSettings.shared.showNavigationCursor.boolValue {
            showCursorDot()
        }
    }

    private func hideAllHighlights() {
        paneOverlay.hide()
        // The cursor dot accompanies the pane overlay, so hide it alongside.
        hideCursorDot()
    }

    // MARK: - Bindings

    private func registerDefaultCommands() {
        // Detach the active tab's content into its own (focused) window, leaving a
        // placeholder in its place. On a placeholder, just re-focuses the detached window.
        registerCommand("tab.detach") { controller in
            controller.focusDetachActiveTab()
        }

        registerCommand("window.new.browser") { _ in
            WindowManager.shared.createBrowserWindow()
        }

        registerCommand("window.new.terminal") { _ in
            WindowManager.shared.createTerminalWindow()
        }

        registerCommand("menu.content") { [weak self] controller in
            guard let surfaceID = self?.targetSurfaceID(in: controller) else { return }
            SurfaceRegistry.shared.showContextMenu(forSurface: surfaceID)
        }

        registerCommand("menu.toolbar") { controller in
            controller.showToolbarMenu()
        }

        // Tab cycling. The "previous" direction is the same command whether reached via the
        // shift layer's Tab or the leader layer's `[`; likewise "next" via Tab or `]`.
        registerCommand("tab.next") { controller in
            controller.selectNextTab()
        }
        registerCommand("tab.previous") { controller in
            controller.selectPreviousTab()
        }

        // Split the active tab's content into a stacked (vertical) arrangement.
        registerCommand("split.vertical") { controller in
            controller.splitActiveTab(.vertical)
        }

        registerCommand("group.close") { controller in
            controller.requestCloseActiveGroup()
        }

        // Undo / redo the last layout change. Structural only: restructures the pane tree
        // without navigating or reloading any surface. Redo is the shift layer's `z`.
        registerCommand("layout.undo") { controller in
            controller.undoLayout()
        }
        registerCommand("layout.redo") { controller in
            controller.redoLayout()
        }
    }

    // MARK: - Lifecycle

    func start() {
        guard keyDownMonitor == nil else { return }
        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKeyDown(event)
        }
        keyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] event in
            self?.handleKeyUp(event)
            return event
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
            // Follow the newly key window for tab-focus tracking. (Leader-driven window
            // moves are recorded explicitly instead — this observer is gated on !isActive.)
            self.focusHistory.track(controller)
        }
        // Leader mode ends when Deepscape stops being the active app — a command that hands off
        // to another app (a hint opening a file in Finder), or ⌘Tab mid-gesture. The key monitors
        // above are local, so the leader key's release, Esc and every other exit would go to the
        // other app and leave command mode stuck on.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, self.isActive else { return }
            sessionLog("LeaderKeyManager: app resigned active")
            self.deactivate()
        }
        // Bind to whatever window is already key at startup, so the first tab is tracked
        // before any focus change occurs.
        if let window = NSApp.keyWindow,
           let controller = WindowController.allControllers.first(where: { $0.window === window }),
           controller.focusable {
            focusHistory.track(controller)
        }
        sessionLog("LeaderKeyManager: started")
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

        // Active — feed the key's down edge to the combo engine, which either recognizes a
        // chord (emitting one virtual key) or hands the physical key straight to the layer
        // dispatch. The dispatch resolves a `keydown` binding (which can enter a held layer),
        // else a `keypress`, walking the active stack top-down — so an arrow resolves to resize
        // on the shift layer when it's up, else to navigation on the base leader layer.
        comboEngine.keyDown(.code(event.keyCode), leaderHeld: event.modifierFlags.contains(leaderModifier))
        return nil
    }

    private func handleKeyUp(_ event: NSEvent) {
        guard isActive else { return }
        comboEngine.keyUp(.code(event.keyCode))
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        let current = event.modifierFlags
        defer { previousModifierFlags = current }
        guard isActive else { return }

        // Treat each modifier as a synthetic key: a newly-held one is a down edge (which can
        // enter a held layer), a released one an up edge (which can commit that layer's
        // gesture and exit it). Doing this before the leader-release check below means a
        // simultaneous "release shift and leader" event commits the gesture before the
        // stack is torn down.
        for mod in Self.trackedModifiers {
            let wasHeld = previousModifierFlags.contains(mod)
            let isHeld = current.contains(mod)
            if isHeld && !wasHeld {
                dispatchKeyDown(.modifier(mod), leaderHeld: current.contains(leaderModifier))
            } else if wasHeld && !isHeld {
                dispatchKeyUp(.modifier(mod))
            }
        }

        // Deactivate when the leader modifier is released (non-sticky only).
        if !isSticky && !current.contains(leaderModifier) {
            deactivate()
        }
    }

    // MARK: - Layer edge dispatch

    /// Handle a key's down edge: enter a layer, or run the resolved command.
    private func dispatchKeyDown(_ key: KeyID, leaderHeld: Bool) {
        // A modal capture layer (hint navigation) owns every key: resolve within it only, then
        // hand anything it doesn't bind to its capture handler — never falling through to the
        // layers below, so leader shortcuts are shadowed while it's up.
        if let capture = layerStack.topCapture() {
            if let action = layerStack.topKeyDown(key) {
                applyKeyDown(action, key: key, leaderHeld: leaderHeld)
            } else if let command = layerStack.topKeyPress(key) {
                execute(command, leaderHeld: leaderHeld)
            } else if let controller = targetController() {
                capture.handler(controller, key)
            }
            return
        }
        // Transparent resolution: the topmost binding wins, unbound keys fall through.
        if let action = layerStack.resolveKeyDown(key) {
            applyKeyDown(action, key: key, leaderHeld: leaderHeld)
            return
        }
        if let command = layerStack.resolveKeyPress(key) {
            execute(command, leaderHeld: leaderHeld)
        }
        // Unmapped key: consumed by the caller, stay active.
    }

    /// Run a resolved `keydown` action: enter a held layer, or execute a command.
    private func applyKeyDown(_ action: LayerAction, key: KeyID, leaderHeld: Bool) {
        switch action {
        case .enterLayer(let name):
            runEnter(of: layerStack.enterLayer(name, enteredBy: key))
            sessionLog("LeaderKeyManager: entered layer '\(name)'")
        case .command(let command):
            execute(command, leaderHeld: leaderHeld)
        }
    }

    /// Run a just-pushed layer's `enter` command, if it has one. Called directly rather than
    /// through `execute`, like `cancel` in `deactivate`: layer setup is part of the gesture, so
    /// it must neither clear the leader highlight nor end the session.
    private func runEnter(of layer: KeyLayer?) {
        guard let enter = layer?.enter, let controller = targetController() else { return }
        sessionLog("LeaderKeyManager: entering layer '\(layer?.name ?? "")' — \(enter.id)")
        enter.handler(controller)
    }

    /// Handle a key's up edge: run any `keyup` command (resolved while the layer it entered
    /// is still on top, so it lands on that layer), then cleanly exit that layer — the clean
    /// exit path never fires the layer's `cancel`.
    private func dispatchKeyUp(_ key: KeyID) {
        if let command = layerStack.resolveKeyUp(key) {
            execute(command, leaderHeld: true)  // a keyup never auto-exits leader mode
        }
        if let layer = layerStack.layerEntered(by: key) {
            layerStack.exitLayer(layer)
            sessionLog("LeaderKeyManager: exited layer '\(layer.name)'")
        }
    }

    /// Run a command with leader-mode semantics: non-navigation commands clear the
    /// highlight, command-mode-exiting ones drop leader mode, and a one-shot command with
    /// the leader modifier already released ends the session.
    private func execute(_ command: KeyCommand, leaderHeld: Bool) {
        // A sheet blocks its window's panes, so a command acting on them is skipped — treated
        // like an unmapped key, leaving leader mode and its highlight as they were.
        if !command.allowedWithSheet, let window = lastFocusedWindow,
           window.sheetParent != nil || window.attachedSheet != nil {
            sessionLog("LeaderKeyManager: skipped \(command.id) — a sheet is up")
            return
        }
        if !command.isNavigation { hideAllHighlights() }
        if command.exitsCommandMode { deactivate() }
        if let controller = targetController() {
            sessionLog("LeaderKeyManager: executing \(command.id)")
            command.handler(controller)
        }
        if !command.exitsCommandMode && !isSticky && !leaderHeld {
            deactivate()
        }
    }

    // MARK: - State

    private func activate() {
        isActive = true
        isSticky = false
        indicatorState.isSticky = false
        lastActivationTime = Date()
        let flags = NSEvent.modifierFlags
        previousModifierFlags = flags
        lastFocusedWindow = NSApp.keyWindow
        // Engage the base (leader) layer, then treat any modifier already held at activation
        // as a down edge, so a layer entered by holding that modifier stacks on immediately.
        // After `lastFocusedWindow` is set, so a layer's `enter` acts on the window in focus.
        layerStack.activateBase()
        for mod in Self.trackedModifiers where flags.contains(mod) {
            if case .enterLayer(let name)? = layerStack.resolveKeyDown(.modifier(mod)) {
                runEnter(of: layerStack.enterLayer(name, enteredBy: .modifier(mod)))
            }
        }
        if let target = currentPaneTarget() {
            navigationCursor = CGPoint(x: target.frame.midX, y: target.frame.midY)
            // Focus tracking is already live via the subscription; no need to record here.
            showHighlight(for: target)
        } else if let window = lastFocusedWindow {
            navigationCursor = CGPoint(x: window.frame.midX, y: window.frame.midY)
        }
        showIndicator()
        sessionLog("LeaderKeyManager: activated")
    }

    private func enterStickyMode() {
        isSticky = true
        indicatorState.isSticky = true
        sessionLog("LeaderKeyManager: sticky mode enabled")
    }

    private func deactivate() {
        if let current = lastFocusedWindow,
           let controller = Self.controller(owning: current),
           controller.focusable,
           controller !== toggleCurrent {
            togglePrevious = toggleCurrent
            toggleCurrent = controller
        }
        // Leader navigation may have changed the key window while didBecomeKey was
        // suppressed (it's gated on !isActive). Re-point tab tracking at the window we're
        // leaving focus on, so subsequent direct focus changes there are tracked. The
        // no-op-if-unchanged guard means re-recording the already-focused tab is harmless.
        if let current = lastFocusedWindow,
           let controller = Self.controller(owning: current),
           controller.focusable {
            focusHistory.track(controller)
        }
        isActive = false
        isSticky = false
        indicatorState.isSticky = false
        lastActivationTime = nil
        navigationCursor = nil
        // Abandon any chord mid-recognition before tearing the stack down, so a buffered key
        // can't dispatch after the session ends.
        comboEngine.reset()
        // Tear the whole stack down and run the `cancel` of any on-demand layer still up
        // (its entering key held as leader mode exits) — a gesture in flight is discarded,
        // not committed, since no clean key-release exit occurred.
        for cancel in layerStack.tearDownAll() {
            if let controller = targetController() { cancel.handler(controller) }
        }
        hideIndicator()
        hideAllHighlights()
        sessionLog("LeaderKeyManager: deactivated")
    }

    func toggleToPreviousWindow() {
        guard let previous = togglePrevious,
              previous.focusable,
              let window = previous.window,
              window.isOnActiveSpace,
              window.isVisible,
              !window.isMiniaturized else { return }
        bringToFront(window)
        togglePrevious = toggleCurrent
        toggleCurrent = previous
        updateFocusedWindow(Self.frontmostSheet(of: window))
        sessionLog("LeaderKeyManager: toggled to window \(window.windowNumber)")
    }

    private func targetController() -> WindowController? {
        if let window = lastFocusedWindow,
           let controller = Self.controller(owning: window) {
            return controller
        }
        return WindowController.allControllers.first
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
            outlineColor: Color.black.opacity(0.15),
            accentColor: AppSettings.shared.globalTheme.color("colors.selectionBg")))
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
