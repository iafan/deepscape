//
//  WindowManager.swift
//  Deepscape
//

import SwiftUI

class WindowManager {
    static let shared = WindowManager()

    private var windows: [NSWindow] = []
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
                      frame: NSRect? = nil, windowID: UUID? = nil,
                      install: ((WindowController) -> Void)? = nil) -> NSWindow {
        let windowController = WindowController()
        if let windowID { windowController.windowID = windowID }
        windowController.configPath = configPath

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
            .surface(.init(title: "New Tab", kind: .new))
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
            windowController.adoptSingleTab(liveTab)
        } else {
            windowController.apply(resolvedConfig)
        }

        windows.append(window)
        SessionManager.shared.windowOpened(windowController)
        // A window's frame lives on NSWindow (not the model), so moving/resizing it wouldn't
        // otherwise mark the session dirty — flag it so the new frame is persisted.
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(
                forName: name, object: window, queue: .main
            ) { _ in SessionManager.shared.markDirty() }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            let w = notification.object as! NSWindow
            if let controller = WindowController.allControllers.first(where: { $0.window === w }) {
                debugLog("WindowManager: window closed (configPath=\(controller.configPath ?? "nil"))")
                SessionManager.shared.windowClosed(controller)
                // The closing window still appears in `allControllers` here (its weak entry
                // clears on dealloc), so exclude it explicitly to reap its now-orphaned
                // surfaces — those not shown in any other window — right away.
                SurfaceRegistry.shared.gcUnreferenced(excluding: controller)
            }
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
            debugLog("WindowManager: moving new window to last active screen \(target.localizedName)")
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
            debugLog("WindowManager: deferred frame=\(NSStringFromRect(window.frame))")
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

    func createBrowserWindow() {
        let config = WindowConfig(scene: .group(.init(children: [
            .surface(.init(title: "Browser", kind: .browser))
        ])))
        createWindow(config: config)
        NSApp.activate(ignoringOtherApps: true)
    }

    func createTerminalWindow() {
        let config = WindowConfig(scene: .group(.init(children: [
            .surface(.init(title: "Terminal", kind: .terminal))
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
class DeepscapeWindow: NSWindow {
    override func performClose(_ sender: Any?) {
        guard let controller = WindowController.allControllers.first(where: { $0.window === self }) else { return }
        // When the window is already down to a single empty New Tab, closing the tab is a
        // no-op (closeTab would only recreate it). In that state Cmd+W should close the
        // window — the standard "close last tab, then close the window" behavior.
        if controller.isEmptyDefault {
            super.performClose(sender)
            return
        }
        guard let tabID = controller.selectedTabID else { return }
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
