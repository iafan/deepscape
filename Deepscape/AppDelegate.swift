//
//  AppDelegate.swift
//  Deepscape
//
//  The AppKit application delegate and app-lifecycle setup. The app uses a classic AppKit entry
//  point (`main.swift`), not the SwiftUI `App` lifecycle, so the delegate owns launch, URL routing,
//  and installing the AppKit menu bar (`AppMenuBuilder`). See `main.swift` for why.
//
//  Created by Igor Afanasyev on 2/12/26.
//

import AppKit
import Combine

/// Tracks whether Deepscape is the current default handler for web links, so UI (the
/// "Register as Default Browser…" menu item) can react. Refreshed whenever the app becomes
/// active — which covers the user confirming the system prompt or changing it in System Settings.
final class DefaultBrowserStatus: ObservableObject {
    static let shared = DefaultBrowserStatus()

    @Published private(set) var isDefault = false

    private static let probe = URL(string: "https://example.com")!

    func refresh() {
        let handler = NSWorkspace.shared.urlForApplication(toOpen: Self.probe)
        let now = handler?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
        if now != isDefault { isDefault = now }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) var shared: AppDelegate!

    /// Set to true when a `deepscape://` control URL handles the cold start — such a URL is a
    /// command (open a config, quit, …), not a session, so it suppresses the default restore.
    /// A plain web/file link does *not* set this: the session is restored and the link opened into it.
    private var coldStartHandledURL = false

    /// True once the deferred launch block has run (session restored / initial window created).
    private var didFinishLaunching = false

    /// Web/file links that arrived during cold start, before any window existed. Opened into the
    /// restored session once launch completes.
    private var pendingColdStartURLs: [URL] = []

    override init() {
        super.init()
        Self.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ExitTrace.install()
        _ = AppSettings.shared
        // Own the menu bar in AppKit (see AppMenuBuilder). This is authoritative because the app
        // uses a classic AppKit entry point (main.swift), not the SwiftUI App lifecycle — so nothing
        // rebuilds NSApp.mainMenu from SwiftUI scenes/commands and overwrites it.
        NSApp.mainMenu = AppMenuBuilder.build()
        NSWindow.allowsAutomaticWindowTabbing = false
        installCLI()
        LeaderKeyManager.shared.start()
        AdBlockManager.shared.start()
        URLHistoryStore.shared.start()
        SystemNotificationForwarder.shared.start()
        SystemHealthMonitor.shared.start()
        DisplayChangeLogger.shared.start()
        MainThreadWatchdog.shared.start()
        MemoryGuard.shared.start()
        TabUsageTracker.shared.start()
        AutomationServer.shared.settingsDidChange()

        // Register Apple Event handler for warm-start URL events
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReply:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )


        // Defer blank window creation so `application(_:open:)` runs first
        DispatchQueue.main.async {
            let pending = self.pendingColdStartURLs
            self.pendingColdStartURLs = []
            if !self.coldStartHandledURL {
                // Restore last session's windows.
                let restored = SessionManager.shared.restoreIfNeeded()
                // A web/file link that launched the app opens in its own new window, so it never
                // disturbs the restored session's layout — the user can attach it wherever.
                pending.forEach { WindowManager.shared.createBrowserWindow(url: $0, title: $0.host) }
                // Fall back to a blank window only when nothing else produced one.
                if !restored && pending.isEmpty {
                    WindowManager.shared.createNewWindow()
                }
            }
            self.didFinishLaunching = true
            // Begin app-wide layout undo/redo once the initial windows exist.
            AppLayoutHistory.shared.start()
            LayoutSync.shared.start()
        }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        DefaultBrowserStatus.shared.refresh()
        // The user may have changed notification permission in System Settings while away.
        SystemNotificationForwarder.shared.refreshAuthorization()
    }

    /// Set by `terminateWithoutConfirmation` for a quit the user didn't ask for interactively.
    private static var skipsQuitConfirmation = false

    /// Quit without the privacy-window confirmation: for the updater, whose helper is already
    /// waiting on this process to exit, and the scripted `quit` URL, which has no one to answer.
    static func terminateWithoutConfirmation() {
        skipsQuitConfirmation = true
        NSApp.terminate(nil)
    }

    // A privacy window isn't restored at the next launch, so quitting loses its tabs; ask first,
    // by the rule for closing several tabs at once (`WindowController.asksBeforeClosing`).
    // Regular windows come back through the session, so they never count.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let lost = WindowController.contentTabsLostOnQuit
        guard WindowController.asksBeforeClosing(contentTabs: lost), !Self.skipsQuitConfirmation else {
            return .terminateNow
        }
        sessionLog("AppDelegate: quit would close \(lost) privacy tab(s), asking")
        Task { @MainActor in
            NSApp.reply(toApplicationShouldTerminate: await WindowController.confirmQuit(losing: lost))
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        ExitTrace.markQuittingNormally()
        // Snapshot the still-open windows before they close during quit, so the session
        // persists across relaunch.
        SessionManager.shared.prepareForTermination()
        // Flush any unsaved URL-history changes before we exit.
        URLHistoryStore.shared.prepareForTermination()
        AutomationServer.shared.stop()
    }

    // Cold start — URL arrives before applicationDidFinishLaunching completes
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        sessionLog("AppDelegate: application(_:open:) URL: \(url.absoluteString)")
        routeURL(url)
    }

    // Warm start — intercepted via Apple Event handler
    @objc func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        guard let urlString = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: urlString) else { return }
        sessionLog("AppDelegate: handleGetURLEvent URL: \(url.absoluteString)")
        routeURL(url)
    }

    private func routeURL(_ url: URL) {
        // Web / local-file links handed to us as the default browser open in a browser tab.
        if LinkRouter.isWebScheme(url) || url.scheme?.lowercased() == "file" {
            // During cold start no window exists yet — queue the link and let the deferred
            // launch block restore the session first, then open it there.
            if didFinishLaunching {
                openInBrowser(url)
            } else {
                pendingColdStartURLs.append(url)
            }
            return
        }

        // A `deepscape://` control URL is a command, not a session — suppress the default restore.
        coldStartHandledURL = true

        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        switch components.host {
        case "open":
            ConfigFileHandler.shared.handleOpen(url)
        case "close":
            ConfigFileHandler.shared.handleClose(url)
        case "quit":
            sessionLog("AppDelegate: received quit URL")
            Self.terminateWithoutConfirmation()
        default:
            sessionLog("AppDelegate: unknown URL host: \(components.host ?? "nil")")
        }
    }

    /// Open a link handed to us by another app, or activated in one of our own panes (see
    /// `LinkRouter`): as a new tab in the active group of the frontmost window on this Space
    /// (`WindowController.frontmost`), raised so the tab is seen even when a utility window
    /// such as About holds key; otherwise in a fresh browser window. A program's private window
    /// is passed over: the program could see the link there.
    func openInBrowser(_ url: URL) {
        if let controller = WindowController.frontmost, !controller.profile.kind.isAutomation {
            controller.openURL(url)
            controller.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            WindowManager.shared.createBrowserWindow(url: url, title: url.host)
        }
    }

    /// Ask macOS to make Deepscape the default handler for web links. This surfaces the
    /// system's confirmation prompt — it can't be set silently.
    func registerAsDefaultBrowser() {
        let me = Bundle.main.bundleURL
        for scheme in ["http", "https"] {
            NSWorkspace.shared.setDefaultApplication(at: me, toOpenURLsWithScheme: scheme) { error in
                if let error {
                    sessionLog("AppDelegate: setDefaultApplication for \(scheme) failed: \(error.localizedDescription)")
                }
                DispatchQueue.main.async { DefaultBrowserStatus.shared.refresh() }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        sessionLog("AppDelegate: applicationShouldHandleReopen hasVisibleWindows=\(flag)")

        // During initial launch the deferred restore in applicationDidFinishLaunching owns
        // window creation. A reopen event that races ahead of it (e.g. a double-click launch,
        // where the extra click arrives as a reopen) must not create a window here: it would
        // suppress session restore (restoreIfNeeded only runs when no window exists yet) and
        // leave blank windows instead. Stand down and let the restore path handle it.
        guard didFinishLaunching else {
            sessionLog("AppDelegate: reopen during launch — deferring to session restore")
            return false
        }

        // Check if any Deepscape window is visible on the active Space
        let visibleOnCurrentSpace = WindowController.allControllers.contains { controller in
            guard let window = controller.window else { return false }
            return window.isVisible && window.isOnActiveSpace
        }

        if visibleOnCurrentSpace {
            // Raise back-to-front so the existing stacking survives and the frontmost window
            // stays key. A system-notification banner click also sends a reopen, racing
            // `SurfaceRegistry.revealSurface`; raising in any other order (e.g. controller order)
            // would leave an arbitrary window key on top of the one the banner revealed.
            sessionLog("AppDelegate: bringing existing windows to front")
            let ours = Set(WindowController.allControllers.compactMap { $0.window })
            for window in NSApp.orderedWindows.reversed()
            where ours.contains(window) && window.isVisible && window.isOnActiveSpace {
                window.makeKeyAndOrderFront(nil)
            }
        } else {
            sessionLog("AppDelegate: no visible window on current Space, creating new window")
            WindowManager.shared.createNewWindow()
        }

        return false
    }

    /// This build's own `ds` binary, shipped inside the app bundle.
    static var bundledCLI: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/ds")
    }

    func installCLI() {
        let fm = FileManager.default
        let binDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        let link = binDir.appendingPathComponent("ds")
        let target = Self.bundledCLI

        try? fm.createDirectory(at: binDir, withIntermediateDirectories: true)

        if let existing = try? fm.destinationOfSymbolicLink(atPath: link.path),
           existing == target.path {
            return
        }

        try? fm.removeItem(at: link)
        try? fm.createSymbolicLink(at: link, withDestinationURL: target)
    }
}
