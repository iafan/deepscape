//
//  WindowManager.swift
//  Deepscape
//

import SwiftUI

class WindowManager {
    static let shared = WindowManager()

    private(set) var windows: [NSWindow] = []
    /// The screen of the Deepscape window that most recently became key: where a window opens
    /// when none of its remembered displays is connected.
    private(set) var lastActiveScreen: NSScreen?
    /// The Deepscape window that most recently became key — the one the session marks
    /// `focused`. Tracked here because `NSApp.keyWindow` is nil whenever the app is inactive,
    /// which is when a periodic session flush usually runs.
    private(set) weak var lastKeyWindow: NSWindow?
    private var windowKeyObserver: NSObjectProtocol?

    private init() {
        windowKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let window = notification.object as? NSWindow,
                  WindowController.allControllers.contains(where: { $0.window === window }),
                  let screen = window.screen else { return }
            self?.lastKeyWindow = window
            self?.lastActiveScreen = screen
        }
    }

    @discardableResult
    /// Create a window. When `liveTab` is given, the window is a detached window: that
    /// live tab becomes its whole content (its surface, already in the shared registry,
    /// is reused — not recreated), installed synchronously so the surface is referenced
    /// here before the caller removes it from its source window.
    /// `frame` (screen coords), when given, places the window there instead of at its
    /// resolved placement — used by drag-to-detach to open the new window exactly where
    /// its detach preview sat.
    /// `windowID`/`install` support layout undo/redo: recreating a closed window keeps its
    /// stable id and installs a captured snapshot synchronously (like `liveTab`) instead of
    /// applying a config, so its live surfaces are reused rather than rebuilt.
    func createWindow(config: WindowConfig? = nil, liveTab: Tab? = nil,
                      frame: NSRect? = nil, windowID: UUID? = nil, toolbarHidden: Bool = false,
                      profile: Profile? = nil,
                      install: ((WindowController) -> Void)? = nil) -> NSWindow {
        let windowController = WindowController()
        if let windowID { windowController.windowID = windowID }
        // Assign the default profile before applying the config, so tabs built during `apply`
        // are stamped with the right profile (default persistent, or a privacy profile).
        if let profile { windowController.profile = profile }

        let contentView = ContentView(windowController: windowController)
        let hostingController = DeepscapeHostingController(windowController: windowController, rootView: contentView)

        let window = DeepscapeWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        // Disable native titlebar/background window dragging entirely. The tab strip lives
        // in the titlebar region, and the window server would otherwise drag the *window*
        // when a tab is press-dragged (it builds its draggable-region map from the view
        // hierarchy and ignores a transparent overlay's `mouseDownCanMoveWindow`, and the
        // move latches at physical mouse-down before our handler can veto it). Instead the
        // explicit `WindowDragStripBar` drives moves via `performDrag(with:)`.
        window.isMovable = false
        window.titleVisibility = .hidden
        window.contentViewController = hostingController
        window.setFrameAutosaveName("")
        windowController.install(on: window)

        let resolvedConfig = config ?? singleTabConfig(.new)
        if let install {
            // Restore from a layout snapshot: install synchronously (no `apply`, whose async
            // scene reconcile would clobber it); the deferred block below applies the frame.
            install(windowController)
        } else if let liveTab {
            // Detached window: install the live tab synchronously (no `apply`, whose scene
            // path reconciles a placeholder New Tab in asynchronously and would clobber it).
            // The window is still placed by the deferred block below.
            windowController.adoptSingleTab(liveTab, toolbarHidden: toolbarHidden)
        } else {
            windowController.apply(resolvedConfig)
        }

        windows.append(window)
        SessionManager.shared.windowOpened(windowController)
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            let w = notification.object as! NSWindow
            if let controller = WindowController.allControllers.first(where: { $0.window === w }) {
                sessionLog("WindowManager: window closed (\(controller.windowID))")
                SessionManager.shared.windowClosed(controller)
                // The closing window still appears in `allControllers` here (its weak entry
                // clears on dealloc), so exclude it explicitly to reap its now-orphaned
                // surfaces — those not shown in any other window — right away.
                SurfaceRegistry.shared.gcUnreferenced(excluding: controller, destroyingCapturers: true)
            }
            self.windows.removeAll { $0 === w }
        }

        // Show the window invisibly so SwiftUI can complete its initial
        // layout pass (which overrides the frame). Then place it and reveal.
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)

        DispatchQueue.main.async { [weak self] in
            if let frame {
                // Explicit detach/restore frame: place the window exactly where the drag
                // preview sat (or where the snapshot recorded), bypassing its placements.
                window.setFrame(frame, display: true)
                windowController.placementTracker?.adoptCurrentFrame()
            } else {
                windowController.placeWindow(fallback: self?.lastActiveScreen)
            }
            sessionLog("WindowManager: deferred frame=\(NSStringFromRect(window.frame))")
            window.alphaValue = 1
        }

        return window
    }

    /// Resize a freshly created popup window so its web view's *content* area equals
    /// `contentSize`, measuring the chrome (tab strip, titlebar, insets) from the live layout
    /// rather than hardcoding it. The web view is laid out by SwiftUI a few runloop turns after
    /// the window appears, so this polls until it has a real frame, then grows the window by the
    /// chrome delta and recenters on `screen` (the opener's). No-op once it already fits.
    func fitPopupWindowToContent(_ window: NSWindow, surfaceID: UUID?, contentSize: NSSize, on screen: NSScreen?) {
        guard let surfaceID else { return }
        var attempts = 0
        func adjust() {
            attempts += 1
            guard let webView = SurfaceRegistry.shared.coordinator(for: surfaceID)?.wkWebView,
                  webView.window === window,
                  webView.bounds.width > 1, webView.bounds.height > 1 else {
                if attempts < 40 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: adjust) }
                return
            }
            let webInWindow = webView.convert(webView.bounds, to: nil)
            let targetW = contentSize.width + (window.frame.width - webInWindow.width)
            let targetH = contentSize.height + (window.frame.height - webInWindow.height)
            // Already the right size (chrome was zero, or a prior pass fit it) — leave it.
            if abs(targetW - window.frame.width) < 0.5, abs(targetH - window.frame.height) < 0.5 { return }
            let vis = (screen ?? window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
            window.setFrame(NSRect(x: vis.midX - targetW / 2, y: vis.midY - targetH / 2,
                                   width: targetW, height: targetH),
                            display: true, animate: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: adjust)
    }

    /// Open a new window holding a single browser surface, optionally seeded with `url`.
    /// Central builder for every "new browser window" path — the New Browser Window command,
    /// default-browser link routing, and the Settings / theme-preview panels — so they all
    /// construct the same scene instead of hand-rolling the config tree.
    func createBrowserWindow(url: URL? = nil, title: String? = nil, profile: Profile? = nil,
                             matchingFrame: NSRect? = nil) {
        let config = singleTabConfig(.browser(.init(currentUrl: url)), title: title)
        // When opening from an existing window (e.g. "Open Link in New Window"), match its
        // size and cascade slightly so the new window doesn't perfectly occlude the source.
        createWindow(config: config, frame: matchingFrame.map(cascadedFrame), profile: profile)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// A frame the same size as `source`, offset by a small cascade and clamped to stay fully
    /// within the visible area of the screen it sits on.
    private func cascadedFrame(from source: NSRect) -> NSRect {
        let offset: CGFloat = 26
        var frame = NSRect(x: source.minX + offset, y: source.minY - offset,
                           width: source.width, height: source.height)
        let screen = NSScreen.screens.first { $0.frame.intersects(source) } ?? NSScreen.main
        if let vis = screen?.visibleFrame {
            frame.origin.x = min(max(frame.origin.x, vis.minX), max(vis.minX, vis.maxX - frame.width))
            frame.origin.y = min(max(frame.origin.y, vis.minY), max(vis.minY, vis.maxY - frame.height))
        }
        return frame
    }

    /// Open a new privacy (incognito) window: an ordinary blank window whose new tabs get the
    /// shared ephemeral profile, so nothing they do touches disk or normal browsing. Starts on
    /// the tab type selector, which shows the privacy-mode marker.
    func createPrivacyWindow() {
        createWindow(profile: ProfileManager.shared.profile(for: .privacy))
        NSApp.activate(ignoringOtherApps: true)
    }

    func createTerminalWindow() {
        createWindow(config: singleTabConfig(.terminal(.init())))
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Open a plain new window — ⌘N, and the blank window the app falls back to when none is on
    /// screen — starting on the tab chosen in **Settings → Tab Management → New windows open
    /// with**: a browser, a terminal, or ("Ask each time") the tab type selector.
    func createNewWindow() {
        let content: PaneConfig.SurfaceConfig.Content
        switch AppSettings.shared.newWindowTab.stringValue {
        case "terminal": content = .terminal(.init())
        case "browser": content = .browser(.init())
        default: content = .new
        }
        createWindow(config: singleTabConfig(content))
    }

    /// A window scene of one group holding one app-built starting tab — the shape shared by
    /// every fresh window (`createNewWindow`, `createBrowserWindow`, `createTerminalWindow`).
    private func singleTabConfig(_ content: PaneConfig.SurfaceConfig.Content,
                                 title: String? = nil) -> WindowConfig {
        WindowConfig(scene: .group(.init(children: [.surface(.placeholder(content, title: title))])))
    }

    /// Recreate a window closed (or detached-away) since a layout snapshot, restoring its
    /// stable id, frame, profile, and captured tree. Used by app-wide layout undo/redo.
    @discardableResult
    func createWindowForRestore(_ snapshot: WindowLayoutSnapshot) -> NSWindow {
        createWindow(
            frame: snapshot.frame,
            windowID: snapshot.windowID,
            profile: ProfileManager.shared.profile(for: snapshot.profileKind),
            install: { $0.installWindowSnapshot(snapshot, applyFrame: false) }
        )
    }
}

/// NSWindow subclass that routes Cmd+W (performClose:) to close the current
/// tab instead of the window, and drives keyboard focus between panes (focus-follows-click,
/// and which views may take focus). Closing a populated last tab replaces it with a
/// fresh New Tab (the window stays open); a second Cmd+W — now on that lone New
/// Tab — closes the window, matching the standard "close last tab, then window".
class DeepscapeWindow: NSWindow {
    // A key the focused web content declines (a plain letter on a non-editable page, say) rides
    // the responder chain up to the window unconsumed, and `NSWindow`'s default `noResponder(for:)`
    // fires the system alert (`NSBeep()`) for it. Even with the alert volume at zero, that alert
    // momentarily activates the default audio output device — enough to wake idle Bluetooth
    // headphones on every such keystroke (the wake happens whether or not any sound is audible).
    // Swallow the alert for key events only. Safe: typing, editing commands (backspace, arrows)
    // and menu shortcuts are all consumed before the event could reach here, so only a genuinely
    // unhandled key is dropped. Non-key events keep the default behavior.
    override func noResponder(for eventSelector: Selector) {
        let keyEventSelectors: Set<Selector> = [
            #selector(NSResponder.keyDown(with:)),
            #selector(NSResponder.keyUp(with:)),
        ]
        if keyEventSelectors.contains(eventSelector) {
            return
        }
        super.noResponder(for: eventSelector)
    }

    // Every first-responder change passes through here — a click, Tab traversal (including
    // WebKit handing focus off a page's last element), a page or SwiftUI claiming focus — so
    // this is where a surface outside the active pane is kept from taking focus
    // (`WindowController.admitsFirstResponder`), and where the active pane follows keyboard
    // focus instead of only mouse clicks.
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if !admitsFocusChangeDuringClick(to: responder) { return false }
        if let view = responder as? NSView, let controller, !controller.admitsFirstResponder(view) {
            return false
        }
        let changed = super.makeFirstResponder(responder)
        if changed {
            controller?.firstResponderDidChange(to: firstResponder)
        }
        return changed
    }

    /// The view a mouse-down being dispatched landed on; nil between clicks.
    private var clickedView: NSView?

    private var controller: WindowController? {
        WindowController.allControllers.first(where: { $0.window === self })
    }

    // Focus-follows-click. `super.sendEvent` returns only once the clicked view has handled the
    // mouse-down — for a text field, after its field editor's tracking loop ends on mouse-up —
    // so the pane is activated before the click (`paneClickWillDispatch`) and focus settled
    // once it's handled (`paneClickDidDispatch`).
    override func sendEvent(_ event: NSEvent) {
        guard event.type == .leftMouseDown, let controller else { return super.sendEvent(event) }
        let focusBefore = focusedElement
        let outerClickedView = clickedView
        clickedView = contentView?.superview?.hitTest(event.locationInWindow)
        let switchedPane = controller.paneClickWillDispatch(event, onto: clickedView)
        super.sendEvent(event)
        clickedView = outerClickedView
        controller.paneClickDidDispatch(switchedPane: switchedPane,
                                        clickMovedFocus: focusedElement !== focusBefore)
    }

    /// The element holding keyboard focus. Every text field edits through the window's one
    /// shared field editor, so for a field it's the field itself (the editor's delegate) —
    /// focus moving from one URL bar to another leaves the first responder unchanged.
    private var focusedElement: AnyObject? {
        if let editor = firstResponder as? NSTextView, editor.isFieldEditor { return editor.delegate }
        return firstResponder
    }

    /// Whether `responder` may take focus while a click is being dispatched. A click on a text
    /// field runs its field editor's mouse-tracking loop, and work that runs inside that loop
    /// (a page script focusing itself, a deferred focus change) could move focus elsewhere —
    /// which tears the editor down while AppKit still tracks it, and the loop then spins
    /// forever. So while a click on the focused field is in progress, focus stays within the
    /// clicked view.
    private func admitsFocusChangeDuringClick(to responder: NSResponder?) -> Bool {
        guard let clickedView, let editor = firstResponder as? NSTextView, editor.isFieldEditor,
              editor.isDescendant(of: clickedView) else { return true }
        if let view = responder as? NSView, view === editor || view.isDescendant(of: clickedView) {
            return true
        }
        sessionLog("DeepscapeWindow: refused first responder for \(responder.map { String(describing: type(of: $0)) } ?? "nil") — a click on the focused text field is in progress")
        return false
    }

    // The close button bypasses `performClose` and closes the window outright, taking every
    // tab with it, so it is pointed at `closeButtonClicked`, which may ask first
    // (`WindowController.requestWindowClose`). Programmatic `close()` calls stay direct.
    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask,
                  backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        if let button = standardWindowButton(.closeButton) {
            button.target = self
            button.action = #selector(closeButtonClicked(_:))
        }
    }

    @objc private func closeButtonClicked(_ sender: Any?) {
        guard let controller else { return close() }
        controller.requestWindowClose()
    }

    override func performClose(_ sender: Any?) {
        guard let controller, let tabID = controller.selectedTabID else { return }
        // Cmd+W always closes the current tab, asking first only when it holds a layout of
        // several tabs. closeTab handles the tail cases itself: closing the last content tab
        // drops back to a New Tab, and closing that New Tab (the last tab) closes the window.
        controller.requestCloseTab(id: tabID)
    }
}

/// Hosting controller that owns the WindowController so it stays alive
/// for the lifetime of the window (ContentView holds it as @ObservedObject,
/// which doesn't own the object).
class DeepscapeHostingController<Content: View>: NSHostingController<Content> {
    let windowController: WindowController

    init(windowController: WindowController, rootView: Content) {
        self.windowController = windowController
        super.init(rootView: rootView)
        // Prevent NSHostingController from overriding the window frame
        // with its preferred content size during SwiftUI layout passes.
        self.sizingOptions = []
    }

    @MainActor @preconcurrency required dynamic init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
