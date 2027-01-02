//
//  TerminalView.swift
//  Deepscape
//
//  The NSView that hosts a GhosttyKit terminal surface.
//

import Cocoa
import GhosttyKit

// MARK: - NSView Container

/// Everything needed to start a terminal's contents. Stored on the container so a manual
/// (non-autorun) command can be started later, on a click, and so the surface can be
/// re-started with the same parameters when the process exits.
struct TerminalLaunchSpec {
    var workingDirectory: String?
    var command: String?
    /// With a `command`, whether it runs immediately (true) or waits for a click (false).
    var autorun: Bool
    var envVars: [(key: String, value: String)]
    var sendSequence: [SendStep]?
    /// Whether it waits for the user whatever `autorun` says (see `Surface.needsApproval`).
    var needsApproval = false

    /// What the terminal would run, or type, once the user starts it: the text of its card. nil when it
    /// starts by itself.
    var waitingText: String? {
        if command == nil && !(needsApproval && sendSequence != nil) { return nil }
        if autorun && !needsApproval { return nil }
        return command ?? SendStep.summary(sendSequence ?? [])
    }
}

/// NSView subclass that hosts a single Ghostty terminal surface.
/// Handles Metal rendering, keyboard/mouse input, and resize events.
final class TerminalContainer: NSView {
    var surface: ghostty_surface_t?
    var onSurfaceClosed: (() -> Void)?
    var onNotification: ((_ title: String, _ body: String) -> Void)?
    /// Every program status report (OSC 7501) from this terminal, for the `EventBus`.
    var onProgramStatus: ((ProgramStatusReport) -> Void)?
    /// Fired with the address of the link under the pointer, and nil when the pointer leaves
    /// it. libghostty detects links while ⌘ is held, as that's when they're clickable — and,
    /// with the experimental `terminal.hoverLinksInPrograms`, an OSC 8 link on a plain hover
    /// in a program that captures the mouse.
    var onLinkHover: ((_ url: String?) -> Void)?
    /// Fired when the visible rows move — a scroll, or output pushing the screen up — so
    /// anything drawn over particular cells (hint badges) knows it no longer lines up.
    var onViewportChange: (() -> Void)?
    /// Fired when the live surface appears (true) or is torn down (false). Lets
    /// `TerminalHostView` show its "click to run" card while a manual command hasn't started.
    var onRunningChanged: ((Bool) -> Void)?

    /// Whether a live terminal surface currently exists.
    var hasSurface: Bool { surface != nil }

    /// The pid of the pane's foreground process group leader — the running job, or the
    /// shell itself when idle — or nil with no live surface. The process monitor walks up
    /// from it to find the pane's root process.
    var foregroundPID: pid_t? {
        guard let surface else { return nil }
        let pid = ghostty_surface_foreground_pid(surface)
        return pid > 0 && pid <= UInt64(Int32.max) ? pid_t(pid) : nil
    }

    /// The spec used to start (or re-start) this terminal. Set by `launch` and
    /// `updateLaunchSpec`.
    private var launchSpec: TerminalLaunchSpec?

    /// This terminal's resolved theme variant ("light"/"dark"), from its tab's content
    /// color scheme. Drives a per-surface config override so a light tab renders a light
    /// terminal even while a dark tab sits beside it.
    private(set) var themeVariant: String?

    /// Set the terminal's theme. No-op if unchanged. Applies immediately when the
    /// surface already exists; otherwise `createSurface` applies it once the surface is up.
    func applyTheme(_ variant: String) {
        guard themeVariant != variant else { return }
        themeVariant = variant
        applyThemeToSurface()
    }

    /// The font size as a multiple of the configured one (`Surface.zoom`). Set before the
    /// surface exists, it is applied once it's created.
    var zoom: Double = 1 {
        didSet { if zoom != oldValue { applyZoom() } }
    }

    /// Size the live surface's font to `zoom`, at a whole point size (`TerminalZoom`).
    /// Ghostty's `set_font_size` marks the size as user-adjusted, which a config reload keeps,
    /// so a zoomed terminal re-runs this after one (`TerminalApp.reloadConfig`) to follow a
    /// changed base font size; `reset_font_size` lets reloads drive the size again.
    func applyZoom() {
        guard surface != nil, let size = TerminalZoom.fontSize(for: zoom) else { return }
        if zoom == 1 {
            sendBindingAction("reset_font_size")
        } else {
            sendBindingAction("set_font_size:\(size)")
        }
    }

    /// Push the current theme variant's config onto the live surface.
    func applyThemeToSurface() {
        guard let surface, let variant = themeVariant,
              let cfg = TerminalApp.shared.themeConfig(for: variant) else { return }
        ghostty_surface_update_config(surface, cfg)
    }

    /// The shell's current working directory, as reported by Ghostty's OSC 7 shell
    /// integration (absolute path). Read at session-serialization time so a restored
    /// terminal reopens where it was left. Nil until the shell first reports it.
    var currentPwd: String?

    // Search callbacks (set by TabViewStore)
    var onSearchStart: ((_ needle: String) -> Void)?
    var onSearchTotal: ((_ total: Int?) -> Void)?
    var onSearchSelected: ((_ selected: Int?) -> Void)?
    var onSearchEnd: (() -> Void)?

    /// Send raw text to the terminal's PTY input.
    func sendText(_ text: String) {
        guard let surface else { return }
        let len = UInt(text.utf8.count)
        text.withCString { ptr in
            ghostty_surface_text(surface, ptr, len)
        }
    }

    /// Send a synthetic key event to the terminal surface.
    func sendKeyEvent(keycode: UInt32, mods: Set<KeySpec.Modifier>, action: ghostty_input_action_e) {
        guard let surface else { return }
        var keyEvent = ghostty_input_key_s()
        keyEvent.action = action
        keyEvent.keycode = keycode
        keyEvent.composing = false
        var rawMods = GHOSTTY_MODS_NONE.rawValue
        for mod in mods {
            switch mod {
            case .ctrl:  rawMods |= GHOSTTY_MODS_CTRL.rawValue
            case .shift: rawMods |= GHOSTTY_MODS_SHIFT.rawValue
            case .alt:   rawMods |= GHOSTTY_MODS_ALT.rawValue
            case .cmd:   rawMods |= GHOSTTY_MODS_SUPER.rawValue
            }
        }
        keyEvent.mods = ghostty_input_mods_e(rawValue: rawMods)
        _ = ghostty_surface_key(surface, keyEvent)
    }

    /// Execute a sequence of send steps (text, key presses, pauses).
    func executeSendSequence(_ steps: [SendStep]) {
        guard surface != nil, !steps.isEmpty else { return }
        executeSendStep(steps, index: 0)
    }

    private func executeSendStep(_ steps: [SendStep], index: Int) {
        guard index < steps.count, surface != nil else { return }
        let step = steps[index]
        switch step {
        case .text(let text):
            sendText(text)
            executeSendStep(steps, index: index + 1)
        case .press(let key):
            sendKeyEvent(keycode: key.keycode, mods: key.modifiers, action: GHOSTTY_ACTION_PRESS)
            sendKeyEvent(keycode: key.keycode, mods: key.modifiers, action: GHOSTTY_ACTION_RELEASE)
            executeSendStep(steps, index: index + 1)
        case .keydown(let key):
            sendKeyEvent(keycode: key.keycode, mods: key.modifiers, action: GHOSTTY_ACTION_PRESS)
            executeSendStep(steps, index: index + 1)
        case .keyup(let key):
            sendKeyEvent(keycode: key.keycode, mods: key.modifiers, action: GHOSTTY_ACTION_RELEASE)
            executeSendStep(steps, index: index + 1)
        case .pause(let ms):
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(ms) / 1000.0) { [weak self] in
                self?.executeSendStep(steps, index: index + 1)
            }
        }
    }

    /// Send a binding action string to the Ghostty surface.
    func sendBindingAction(_ action: String) {
        guard let surface else { return }
        ghostty_surface_binding_action(surface, action, UInt(action.utf8.count))
    }
    private var windowFocusObservers: [NSObjectProtocol] = []

    // Only a live terminal is a candidate for keyboard focus from a click or the key-view
    // loop, so neither hands the empty view of a pending manual command focus meant for its
    // run card. `makeFirstResponder` doesn't consult this — `SurfaceHostView.focusContent`
    // is what routes explicit focus to the card instead.
    override var acceptsFirstResponder: Bool { surface != nil }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        registerForDraggedTypes([.string, .fileURL, .URL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        removeWindowFocusObservers()
        // Free the ghostty surface if it wasn't already torn down explicitly. ghostty
        // holds this view as the surface's `userdata` (unretained); if the container is
        // released without the surface being freed, `ghostty_app_tick` keeps walking a
        // dangling pointer and crashes in a callback. `destroySurface` is a no-op when
        // the surface is already nil, so this is safe after an explicit teardown.
        destroySurface()
    }

    // MARK: Lifecycle

    /// Prepare this terminal with `spec`. Starts the surface immediately for an interactive
    /// shell or an autorun command; for one that waits (`TerminalLaunchSpec.waitingText`) it
    /// stays idle — `TerminalHostView` shows a "click to run" card and calls `start()` when
    /// the user runs it.
    func launch(_ spec: TerminalLaunchSpec) {
        launchSpec = spec
        if spec.waitingText == nil { start() }
    }

    /// Replace the stored spec without touching a live surface — the next `start` uses it.
    func updateLaunchSpec(_ spec: TerminalLaunchSpec) {
        launchSpec = spec
    }

    /// Create the surface for the stored spec and run its send sequence. Triggered on the
    /// Run tap (via `TabViewStore.startTerminal`) and by `launch` for non-manual terminals.
    func start() {
        guard let spec = launchSpec else { return }
        createSurface(
            workingDirectory: spec.workingDirectory,
            command: spec.command.map(Self.interactiveShellCommand),
            envVars: spec.envVars
        )
        if let sendSequence = spec.sendSequence {
            executeSendSequence(sendSequence)
        }
    }

    /// Wrap a user command so it resolves and runs exactly as it would when typed at an
    /// interactive shell prompt. Ghostty execs a bare command in a minimal, non-interactive
    /// shell (on macOS, `login … /bin/bash --noprofile --norc -c "exec -l <cmd>"`) that
    /// doesn't source the user's shell config, so PATH additions from `~/.zprofile` /
    /// `~/.zshrc` (where tools like `claude`, nvm, or Homebrew shims are put) are missing
    /// and the command isn't found. Redirecting `<cmd>` to the user's own login +
    /// interactive shell (`$SHELL -l -i -c`) sources those files first, so lookup matches
    /// the interactive shell. Ghostty already prepends `exec -l`, so we must not add our
    /// own `exec` here — the wrapper execs our shell directly, leaving no extra process.
    static func interactiveShellCommand(_ command: String) -> String {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let escaped = command.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(shell)' -l -i -c '\(escaped)'"
    }

    func createSurface(
        workingDirectory: String?,
        command: String?,
        envVars: [(key: String, value: String)] = []
    ) {
        guard let app = TerminalApp.shared.app else {
            sessionLog("TerminalContainer: no TerminalApp available")
            return
        }

        var cfg = ghostty_surface_config_new()
        cfg.platform_tag = GHOSTTY_PLATFORM_MACOS
        cfg.platform = ghostty_platform_u(
            macos: ghostty_platform_macos_s(
                nsview: Unmanaged.passUnretained(self).toOpaque()
            )
        )
        cfg.userdata = Unmanaged.passUnretained(self).toOpaque()
        cfg.scale_factor = Double(window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        cfg.font_size = 0 // inherit from ghostty config

        // Keep C strings alive until ghostty_surface_new returns.
        var cStrings: [UnsafeMutablePointer<CChar>] = []
        defer { cStrings.forEach { $0.deallocate() } }

        func cdup(_ s: String) -> UnsafeMutablePointer<CChar> {
            let ptr = strdup(s)!
            cStrings.append(ptr)
            return ptr
        }

        if let workingDirectory { cfg.working_directory = UnsafePointer(cdup(workingDirectory)) }
        if let command { cfg.command = UnsafePointer(cdup(command)) }

        var envBuf: UnsafeMutableBufferPointer<ghostty_env_var_s>?
        if !envVars.isEmpty {
            let buf = UnsafeMutableBufferPointer<ghostty_env_var_s>.allocate(capacity: envVars.count)
            for (i, ev) in envVars.enumerated() {
                buf[i] = ghostty_env_var_s(key: UnsafePointer(cdup(ev.key)), value: UnsafePointer(cdup(ev.value)))
            }
            cfg.env_vars = buf.baseAddress
            cfg.env_var_count = envVars.count
            envBuf = buf
        }

        surface = ghostty_surface_new(app, &cfg)
        envBuf?.deallocate()

        guard surface != nil else {
            sessionLog("TerminalContainer: ghostty_surface_new failed")
            return
        }

        // Send initial size
        updateSurfaceSize()

        // Set up mouse tracking
        updateTrackingAreas()

        // Initialize focus to match first-responder reality. A newly created surface
        // defaults to focused, so a background pane (e.g. the second terminal of a
        // restored split) would show a blinking cursor even though it isn't the first
        // responder. The active pane, which is (or becomes) first responder, stays lit.
        if let surface {
            let focused = window?.isKeyWindow == true && window?.firstResponder === self
            ghostty_surface_set_focus(surface, focused)
        }

        // Apply this tab's theme (set before the surface existed, or the default) and
        // register so the theme can be re-applied after a settings reload.
        TerminalApp.shared.registerContainer(self)
        applyThemeToSurface()
        if zoom != 1 { applyZoom() }

        onRunningChanged?(true)
    }

    func destroySurface() {
        if let s = surface {
            ghostty_surface_free(s)
            surface = nil
            sessionLog("TerminalContainer: surface destroyed")
            onRunningChanged?(false)
        }
    }

    @objc func reloadSurface() {
        sessionLog("TerminalContainer: reloading surface")
        onSurfaceClosed?()
    }

    // MARK: Context Menu

    /// Pop the context menu at the pointer, or at the terminal's center when the pointer is
    /// elsewhere — the keyboard path to it (`SurfaceRegistry.showContextMenu`).
    func showContextMenu() {
        guard let event = keyboardRightClick(), let menu = menu(for: event) else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    /// AppKit maps Control-Return to this action, which would open the context menu; a terminal
    /// program may bind that key, so it goes to Ghostty like any other keystroke. An invocation
    /// not driven by a key press (an accessibility client) still gets the menu.
    override func showContextMenuForSelection(_ sender: Any?) {
        if let event = NSApp.currentEvent, event.type == .keyDown {
            keyDown(with: event)
        } else {
            super.showContextMenuForSelection(sender)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let reload = NSMenuItem(title: "Reload", action: #selector(reloadSurface), keyEquivalent: "")
        reload.target = self
        reload.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Reload")
        menu.addItem(reload)
        return menu
    }

    // MARK: Layout & Backing

    override func layout() {
        super.layout()
        updateSurfaceSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyContentScale()
    }

    /// Push the current backing scale factor to Ghostty *and* the render layer(s).
    /// Called on creation-in-window and whenever the backing scale changes (dragging
    /// between displays with different DPI). Ghostty renders into a Metal layer whose
    /// `contentsScale` AppKit does not reliably update on its own, so set it explicitly
    /// (matching Ghostty's own macOS embedding) — otherwise a window dragged across a
    /// 1x/2x boundary keeps the old scale and text renders at 2x/0.5x the right size.
    private func applyContentScale() {
        guard let surface, let window else { return }
        let scale = window.backingScaleFactor
        layer?.contentsScale = scale
        layer?.sublayers?.forEach { $0.contentsScale = scale }
        ghostty_surface_set_content_scale(surface, scale, scale)
        updateSurfaceSize()
    }

    private func updateSurfaceSize() {
        guard let surface else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let w = UInt32(bounds.width * scale)
        let h = UInt32(bounds.height * scale)
        guard w > 0, h > 0 else { return }
        ghostty_surface_set_size(surface, w, h)
    }

    /// Re-target Ghostty's renderer at this view's current display. Ghostty drives its
    /// Metal rendering (and its vsync) off the window/display the view lives on; when the
    /// view moves to another window it stays bound to the old one, so the new window's
    /// drawable is never refreshed. Push the current screen's display id (matching Ghostty's
    /// own macOS embedding, which does this on window/screen changes) to rebind the renderer.
    private func updateDisplayID() {
        guard let surface, let displayID = window?.screen?.displayID else { return }
        // Skip when the display hasn't changed: each set_display_id is a blocking push onto
        // the renderer's mailbox plus a wakeup, and Ghostty ignores an unchanged id anyway
        // (`DisplayLink.sync`). A same-window/same-screen tab reparent pushes the same id, so
        // only a genuine cross-display move is worth the round trip.
        guard displayID != lastDisplayID else { return }
        lastDisplayID = displayID
        ghostty_surface_set_display_id(surface, displayID)
    }

    /// The display id last pushed to the renderer, to dedupe redundant `updateDisplayID()` calls.
    private var lastDisplayID: UInt32?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        // AppKit doesn't call `resignFirstResponder` on a view removed from its window, so a
        // tab switch reports the focus loss here; otherwise the hidden terminal's program goes
        // on believing it is focused. The layer keeps the hidden terminal's last frame, which is
        // the first thing shown when the tab returns, so a terminal that had focus holds its
        // focused cursor rather than flashing the unfocused outline.
        if newWindow == nil, let surface, let window {
            if window.isKeyWindow, window.firstResponder === self {
                ghostty_deepscape_surface_set_hold_cursor(surface, true)
            }
            ghostty_surface_set_focus(surface, false)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeWindowFocusObservers()
        if let surface, let window {
            updateDisplayID()   // rebind the renderer to this window's display after a reparent
            applyContentScale()
            // Only claim focus if we're actually the first responder — otherwise a
            // reparent (e.g. this surface being moved into the inactive pane of a
            // freshly-created split) would relight the cursor even though another pane
            // holds focus. Mirrors the didBecomeKey observer's firstResponder check.
            ghostty_surface_set_focus(surface, window.isKeyWindow && window.firstResponder === self)
            // A cross-window reparent leaves the renderer showing a stale frame until
            // something forces a draw. viewDidMoveToWindow can run before layout gives us
            // real `bounds`, so re-push scale/size and force a frame on the next tick, once
            // bounds are settled.
            DispatchQueue.main.async { [weak self] in
                guard let self, let surface = self.surface, self.window != nil else { return }
                self.updateDisplayID()
                self.applyContentScale()
                ghostty_surface_draw(surface)
            }
            // Focus normally arrives within a few runloop ticks and releases the held cursor
            // (`becomeFirstResponder`). This covers a terminal that returns without it, which
            // must show the unfocused outline.
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in
                guard let self, let surface = self.surface, self.window != nil else { return }
                ghostty_deepscape_surface_set_hold_cursor(surface, false)
            }
        }
        if let window {
            let nc = NotificationCenter.default
            windowFocusObservers.append(nc.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                guard let self, let surface = self.surface else { return }
                if self.window?.firstResponder === self {
                    ghostty_surface_set_focus(surface, true)
                }
            })
            windowFocusObservers.append(nc.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                guard let self, let surface = self.surface else { return }
                ghostty_surface_set_focus(surface, false)
            })
        }
    }

    private func removeWindowFocusObservers() {
        let nc = NotificationCenter.default
        for observer in windowFocusObservers {
            nc.removeObserver(observer)
        }
        windowFocusObservers.removeAll()
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if let surface {
            ghostty_surface_set_focus(surface, true)
            // After the focus, so no frame in between is drawn as unfocused.
            ghostty_deepscape_surface_set_hold_cursor(surface, false)
        }
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if let surface { ghostty_surface_set_focus(surface, false) }
        return result
    }

    // MARK: Mouse tracking

    override func updateTrackingAreas() {
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    // MARK: Cursor

    /// The pointer shape libghostty last requested for this surface (see `NSCursor.ghostty`).
    /// Starts as the I-beam, matching Ghostty.app, until the surface asks for another.
    var cursor: NSCursor = .iBeam {
        didSet {
            guard cursor !== oldValue, let window else { return }
            window.invalidateCursorRects(for: self)
            // Cursor rects only re-apply on the next mouse move, so a shape change driven
            // by a modifier press (Cmd over a link) would otherwise wait for a wiggle.
            let pos = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if window.isKeyWindow, visibleRect.contains(pos) { cursor.set() }
        }
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: cursor)
    }

    // MARK: Keyboard Input

    override func keyDown(with event: NSEvent) {
        guard let surface else { return }
        let mods = Self.ghosttyMods(event.modifierFlags)
        var keyEvent = ghostty_input_key_s()
        keyEvent.action = event.isARepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS
        keyEvent.mods = mods
        keyEvent.consumed_mods = Self.ghosttyMods(event.modifierFlags.subtracting([.control, .command]))
        keyEvent.keycode = UInt32(event.keyCode)
        keyEvent.composing = false

        // Compute unshifted codepoint (character with no modifiers applied)
        if let chars = event.characters(byApplyingModifiers: []),
           let codepoint = chars.unicodeScalars.first {
            keyEvent.unshifted_codepoint = codepoint.value
        }

        // Filter the text to send: skip control characters (Ghostty encodes
        // those itself) and macOS PUA function-key placeholders (U+F700–U+F8FF)
        // which would otherwise be sent as literal UTF-8 garbage.
        let text: String? = {
            guard let chars = event.characters, !chars.isEmpty else { return nil }
            if chars.count == 1, let scalar = chars.unicodeScalars.first {
                if scalar.value < 0x20 { return nil }
                if scalar.value >= 0xF700 && scalar.value <= 0xF8FF { return nil }
            }
            return chars
        }()

        if let text, !text.isEmpty,
           let firstByte = text.utf8.first, firstByte >= 0x20 {
            text.withCString { ptr in
                keyEvent.text = ptr
                _ = ghostty_surface_key(surface, keyEvent)
            }
        } else {
            _ = ghostty_surface_key(surface, keyEvent)
        }
    }

    override func keyUp(with event: NSEvent) {
        guard let surface else { return }
        var keyEvent = ghostty_input_key_s()
        keyEvent.action = GHOSTTY_ACTION_RELEASE
        keyEvent.mods = Self.ghosttyMods(event.modifierFlags)
        keyEvent.keycode = UInt32(event.keyCode)
        _ = ghostty_surface_key(surface, keyEvent)
    }

    // MARK: Mouse Input

    override func mouseDown(with event: NSEvent) {
        guard let surface else { return }
        window?.makeFirstResponder(self)
        _ = ghostty_surface_mouse_button(
            surface, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT,
            Self.ghosttyMods(event.modifierFlags))
    }

    override func mouseUp(with event: NSEvent) {
        guard let surface else { return }
        _ = ghostty_surface_mouse_button(
            surface, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT,
            Self.ghosttyMods(event.modifierFlags))
    }

    override func rightMouseDown(with event: NSEvent) {
        if let surface {
            _ = ghostty_surface_mouse_button(
                surface, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_RIGHT,
                Self.ghosttyMods(event.modifierFlags))
        }
        super.rightMouseDown(with: event)
    }

    override func rightMouseUp(with event: NSEvent) {
        guard let surface else { return }
        _ = ghostty_surface_mouse_button(
            surface, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_RIGHT,
            Self.ghosttyMods(event.modifierFlags))
    }

    override func mouseMoved(with event: NSEvent) {
        sendMousePos(event)
    }

    override func mouseDragged(with event: NSEvent) {
        sendMousePos(event)
    }

    override func rightMouseDragged(with event: NSEvent) {
        sendMousePos(event)
    }

    private func sendMousePos(_ event: NSEvent) {
        guard let surface else { return }
        let pos = convert(event.locationInWindow, from: nil)
        // isFlipped=true so pos is already in top-left origin, matching Ghostty.
        ghostty_surface_mouse_pos(
            surface, pos.x, pos.y,
            Self.ghosttyMods(event.modifierFlags))
    }

    override func scrollWheel(with event: NSEvent) {
        guard let surface else { return }
        var x = event.scrollingDeltaX
        var y = event.scrollingDeltaY
        if event.hasPreciseScrollingDeltas {
            x *= 2
            y *= 2
        }

        var mods: ghostty_input_scroll_mods_t = 0
        if event.hasPreciseScrollingDeltas { mods |= 1 }
        // Encode momentum phase in bits 1-3
        switch event.momentumPhase {
        case .began:      mods |= (1 << 1)
        case .stationary: mods |= (2 << 1)
        case .changed:    mods |= (3 << 1)
        case .ended:      mods |= (4 << 1)
        case .cancelled:  mods |= (5 << 1)
        case .mayBegin:   mods |= (6 << 1)
        default: break
        }

        ghostty_surface_mouse_scroll(surface, x, y, mods)
    }

    // MARK: Drag & Drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let pb = sender.draggingPasteboard
        if pb.canReadObject(forClasses: [NSURL.self, NSString.self], options: nil) {
            return .copy
        }
        return []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let surface else { return false }
        let pb = sender.draggingPasteboard

        // URLs and file paths are typed in: shell-escaped onto one line, they can't run
        // anything on their own.
        // Priority 1: URL type (e.g. dragged from browser address bar)
        if let urlString = pb.string(forType: .URL), !urlString.isEmpty {
            sendText(escapeForShell(urlString))
        }
        // Priority 2: File URLs
        else if case let urls = pb.droppedFileURLs(foldersIncluded: true), !urls.isEmpty {
            sendText(urls.map { escapeForShell($0.path) }.joined(separator: " "))
        }
        // Priority 3: Plain string, unescaped — pasted rather than typed, so a drop holding a
        // newline asks first (paste protection, via `confirm_read_clipboard_cb`) and reaches
        // the program as a bracketed paste instead of running line by line.
        else if let str = pb.string(forType: .string), !str.isEmpty {
            str.withCString { ptr in
                ghostty_surface_paste_text(surface, ptr, UInt(str.utf8.count))
            }
        } else {
            return false
        }
        return true
    }

    private func escapeForShell(_ str: String) -> String {
        let special: Set<Character> = [
            "\\", " ", "(", ")", "[", "]", "{", "}", "<", ">",
            "\"", "'", "`", "!", "#", "$", "&", ";", "|", "*", "?", "\t",
        ]
        var result = ""
        result.reserveCapacity(str.count)
        for ch in str {
            if special.contains(ch) {
                result.append("\\")
            }
            result.append(ch)
        }
        return result
    }

    // MARK: Modifier Conversion

    static func ghosttyMods(_ flags: NSEvent.ModifierFlags) -> ghostty_input_mods_e {
        var mods = GHOSTTY_MODS_NONE.rawValue
        if flags.contains(.shift)   { mods |= GHOSTTY_MODS_SHIFT.rawValue }
        if flags.contains(.control) { mods |= GHOSTTY_MODS_CTRL.rawValue }
        if flags.contains(.option)  { mods |= GHOSTTY_MODS_ALT.rawValue }
        if flags.contains(.command) { mods |= GHOSTTY_MODS_SUPER.rawValue }
        if flags.contains(.capsLock) { mods |= GHOSTTY_MODS_CAPS.rawValue }
        // Sided modifiers, so keybindings and programs can tell right-hand keys apart.
        // Ghostty's mods can't express both sides held at once; the right bit wins,
        // as in Ghostty.app's `Ghostty.ghosttyMods` (MIT License, Ghostty contributors).
        let raw = flags.rawValue
        if raw & UInt(NX_DEVICERSHIFTKEYMASK) != 0 { mods |= GHOSTTY_MODS_SHIFT_RIGHT.rawValue }
        if raw & UInt(NX_DEVICERCTLKEYMASK) != 0   { mods |= GHOSTTY_MODS_CTRL_RIGHT.rawValue }
        if raw & UInt(NX_DEVICERALTKEYMASK) != 0   { mods |= GHOSTTY_MODS_ALT_RIGHT.rawValue }
        if raw & UInt(NX_DEVICERCMDKEYMASK) != 0   { mods |= GHOSTTY_MODS_SUPER_RIGHT.rawValue }
        return ghostty_input_mods_e(rawValue: mods)
    }
}
