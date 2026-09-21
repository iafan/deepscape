//
//  WindowManager.swift
//  Deepscape
//

import SwiftUI

class WindowManager {
    static let shared = WindowManager()

    private var windows: [NSWindow] = []
    /// Per-window frame restorers (keyed by window), kept alive for the window's lifetime.
    private var frameRestorers: [ObjectIdentifier: WindowFrameRestorer] = [:]
    /// The screen most recently used by a Deepscape window.
    private var lastActiveScreen: NSScreen?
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
            self?.lastActiveScreen = screen
        }
    }

    @discardableResult
    /// Create a window. When `liveTab` is given, the window is a detached window: that
    /// live tab becomes its whole content (its surface, already in the shared registry,
    /// is reused — not recreated), installed synchronously so the surface is referenced
    /// here before the caller removes it from its source window.
    /// `frame` (screen coords), when given, places the window there instead of the
    /// config-derived default — used by drag-to-detach to open the new window exactly where
    /// its detach preview sat.
    /// `windowID`/`install` support layout undo/redo: recreating a closed window keeps its
    /// stable id and installs a captured snapshot synchronously (like `liveTab`) instead of
    /// applying a config, so its live surfaces are reused rather than rebuilt.
    func createWindow(config: WindowConfig? = nil, configPath: String? = nil, liveTab: Tab? = nil,
                      frame: NSRect? = nil, windowID: UUID? = nil, toolbarHidden: Bool = false,
                      profile: Profile? = nil,
                      install: ((WindowController) -> Void)? = nil) -> NSWindow {
        let windowController = WindowController()
        if let windowID { windowController.windowID = windowID }
        windowController.configPath = configPath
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

        var resolvedConfig = config ?? WindowConfig(scene: .group(.init(children: [
            .surface(.init(title: "New Tab", content: .new))
        ])))
        ConfigSyncManager.shared.applyDefaultWindowFrame(to: &resolvedConfig)
        if let install {
            // Restore from a layout snapshot: install synchronously (no `apply`, whose async
            // scene reconcile would clobber it); the deferred block below applies the frame.
            install(windowController)
        } else if let liveTab {
            // Detached window: install the live tab synchronously (no `apply`, whose scene
            // path reconciles a placeholder New Tab in asynchronously and would clobber it).
            // The window frame is still applied by the deferred applyWindowFrame below.
            windowController.adoptSingleTab(liveTab, toolbarHidden: toolbarHidden)
        } else {
            windowController.apply(resolvedConfig)
        }

        windows.append(window)
        SessionManager.shared.windowOpened(windowController)
        // Persist the frame on move/resize (it lives on NSWindow, not the model), and — via
        // WindowFrameRestorer — put the window back to its intended size after a display
        // reconfiguration (KVM switch / monitor unplug), which macOS shrinks but won't restore
        // for a non-movable window.
        frameRestorers[ObjectIdentifier(window)] = WindowFrameRestorer(window: window) {
            SessionManager.shared.markDirty()
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            let w = notification.object as! NSWindow
            if let controller = WindowController.allControllers.first(where: { $0.window === w }) {
                sessionLog("WindowManager: window closed (configPath=\(controller.configPath ?? "nil"))")
                SessionManager.shared.windowClosed(controller)
                // The closing window still appears in `allControllers` here (its weak entry
                // clears on dealloc), so exclude it explicitly to reap its now-orphaned
                // surfaces — those not shown in any other window — right away.
                SurfaceRegistry.shared.gcUnreferenced(excluding: controller, destroyingCapturers: true)
            }
            self.frameRestorers.removeValue(forKey: ObjectIdentifier(w))
            self.windows.removeAll { $0 === w }
        }

        // Show the window invisibly so SwiftUI can complete its initial
        // layout pass (which overrides the frame). Then re-apply the
        // configured frame and reveal.
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)

        // Place the window on the screen where Deepscape windows were last used,
        // so the deferred applyWindowFrame uses that screen's visibleFrame.
        if let target = lastActiveScreen, window.screen !== target {
            sessionLog("WindowManager: moving new window to last active screen \(target.localizedName)")
            window.setFrameOrigin(target.visibleFrame.origin)
        }

        DispatchQueue.main.async {
            if let frame {
                // Explicit detach/restore frame: place the window exactly where the drag
                // preview sat (or where the snapshot recorded), bypassing the config default.
                window.setFrame(frame, display: true)
            } else if install == nil {
                windowController.applyWindowFrame(resolvedConfig)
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
            guard let webView = SurfaceRegistry.shared.coordinators[surfaceID]?.wkWebView,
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
    func createBrowserWindow(url: URL? = nil, title: String = "Browser", profile: Profile? = nil,
                             matchingFrame: NSRect? = nil) {
        let config = WindowConfig(scene: .group(.init(children: [
            .surface(.init(title: title, content: .browser(.init(currentUrl: url))))
        ])))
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
    /// the new-tab chooser, which shows the privacy-mode marker.
    func createPrivacyWindow() {
        createWindow(profile: ProfileManager.shared.profile(for: .privacy))
        NSApp.activate(ignoringOtherApps: true)
    }

    func createTerminalWindow() {
        let config = WindowConfig(scene: .group(.init(children: [
            .surface(.init(title: "Terminal", content: .terminal(.init())))
        ])))
        createWindow(config: config)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Recreate a window closed (or detached-away) since a layout snapshot, restoring its
    /// stable id, frame, and captured tree. Used by app-wide layout undo/redo.
    @discardableResult
    func createWindowForRestore(_ snapshot: WindowLayoutSnapshot) -> NSWindow {
        createWindow(
            configPath: snapshot.configPath,
            frame: snapshot.frame,
            windowID: snapshot.windowID,
            install: { $0.installWindowSnapshot(snapshot, applyFrame: false) }
        )
    }
}

/// NSWindow subclass that routes Cmd+W (performClose:) to close the current
/// tab instead of the window. Closing a populated last tab replaces it with a
/// fresh New Tab (the window stays open); a second Cmd+W — now on that lone New
/// Tab — closes the window, matching the standard "close last tab, then window".
/// Restores a window's frame after a display reconfiguration (KVM switch, monitor
/// unplug/replug). On disconnect macOS shrinks the window to fit the surviving screen;
/// for a non-movable window (ours is, so tab-strip drags don't move it) it then fails to
/// restore the original frame when the display returns — leaving the window shrunk. We
/// remember the last user-intended frame and re-apply it once a screen that can hold it
/// comes back.
final class WindowFrameRestorer {
    private weak var window: NSWindow?
    /// Last frame we believe the user (not the OS) chose — the one to restore to.
    private var intendedFrame: NSRect?
    private var commitWork: DispatchWorkItem?
    private var reconcileWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    /// Called on every move/resize (used to mark the session dirty).
    private let onGeometryChange: () -> Void

    init(window: NSWindow, onGeometryChange: @escaping () -> Void) {
        self.window = window
        self.onGeometryChange = onGeometryChange
        self.intendedFrame = window.frame
        let nc = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            observers.append(nc.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.onGeometryChange()
                self?.scheduleCommit()
            })
        }
        observers.append(nc.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.handleScreenChange() })
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    /// After a move/resize settles, record the frame as user-intended — but only if it fits
    /// its screen. An oversized frame (wider/taller than the screen) is the OS's shrink-to-fit
    /// clamp, not a real choice, so we never adopt it as the restore target.
    private func scheduleCommit() {
        commitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let window = self.window, let vf = window.screen?.visibleFrame else { return }
            let f = window.frame
            if f.width <= vf.width + 1, f.height <= vf.height + 1 { self.intendedFrame = f }
        }
        commitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// A display was added/removed. The move/resize the OS just did (or is about to do) is not
    /// a user choice, so drop any pending commit, then — once the arrangement settles — restore
    /// the intended frame if the current screen can hold it.
    private func handleScreenChange() {
        commitWork?.cancel()
        reconcileWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reconcile() }
        reconcileWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func reconcile() {
        guard let window, let intended = intendedFrame, let vf = window.screen?.visibleFrame else { return }
        // Only restore if the current screen can hold the intended frame and we're not there.
        guard intended.width <= vf.width + 1, intended.height <= vf.height + 1 else { return }
        guard window.frame != intended else { return }
        var target = intended
        // The arrangement may have shifted the screen's origin; keep the window on-screen.
        target.origin.x = min(max(target.origin.x, vf.minX), vf.maxX - target.width)
        target.origin.y = min(max(target.origin.y, vf.minY), vf.maxY - target.height)
        sessionLog("WindowFrameRestorer: restoring frame \(NSStringFromRect(target)) after display change")
        window.setFrame(target, display: true)
    }
}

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

    override func performClose(_ sender: Any?) {
        guard let controller = WindowController.allControllers.first(where: { $0.window === self }),
              let tabID = controller.selectedTabID else { return }
        // Cmd+W always closes the current tab. closeTab handles the tail cases itself:
        // closing the last content tab drops back to a New Tab, and closing that New Tab
        // (the last tab) closes the window.
        controller.closeTab(id: tabID)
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
