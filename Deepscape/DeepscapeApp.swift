//
//  DeepscapeApp.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI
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
        _ = AppSettings.shared
        NSWindow.allowsAutomaticWindowTabbing = false
        installCLI()
        LeaderKeyManager.shared.start()
        AdBlockManager.shared.start()
        URLHistoryStore.shared.start()
        SystemNotificationForwarder.shared.start()
        SystemHealthMonitor.shared.start()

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
                pending.forEach { WindowManager.shared.createBrowserWindow(url: $0, title: $0.host ?? "Browser") }
                // Fall back to a blank window only when nothing else produced one.
                if !restored && pending.isEmpty {
                    WindowManager.shared.createWindow()
                }
            }
            self.didFinishLaunching = true
            // SwiftUI appends CommandMenu menus after the View menu; move Layout up so
            // it sits directly after Edit, as designed.
            self.moveLayoutMenuAfterEdit()
            // Begin app-wide layout undo/redo once the initial windows exist.
            AppLayoutHistory.shared.start()
        }
    }

    /// Relocate the SwiftUI-inserted "Layout" menu to sit right after "Edit".
    private func moveLayoutMenuAfterEdit() {
        guard let mainMenu = NSApp.mainMenu,
              let layoutItem = mainMenu.items.first(where: { $0.title == "Layout" }),
              let editIndex = mainMenu.items.firstIndex(where: { $0.title == "Edit" }) else { return }
        let currentIndex = mainMenu.index(of: layoutItem)
        let target = editIndex + 1
        guard currentIndex != target else { return }
        mainMenu.removeItem(layoutItem)
        mainMenu.insertItem(layoutItem, at: min(target, mainMenu.items.count))
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        DefaultBrowserStatus.shared.refresh()
        // The user may have changed notification permission in System Settings while away.
        SystemNotificationForwarder.shared.refreshAuthorization()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Snapshot the still-open windows before they close during quit, so the session
        // persists across relaunch.
        SessionManager.shared.prepareForTermination()
        // Flush any unsaved URL-history changes before we exit.
        URLHistoryStore.shared.prepareForTermination()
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
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" || scheme == "file" {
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
            ConfigSyncManager.shared.handleOpen(url)
        case "close":
            ConfigSyncManager.shared.handleClose(url)
        case "quit":
            sessionLog("AppDelegate: received quit URL")
            NSApp.terminate(nil)
        case "request-screen-recording-permissions":
            sessionLog("AppDelegate: requesting screen recording permissions")
            CGRequestScreenCaptureAccess()
        default:
            sessionLog("AppDelegate: unknown URL host: \(components.host ?? "nil")")
        }
    }

    /// Open a link handed to us by another app: as a new tab in the front window when one
    /// exists, otherwise in a fresh browser window.
    private func openInBrowser(_ url: URL) {
        let controller = WindowController.allControllers.first { $0.window === NSApp.keyWindow }
            ?? WindowController.allControllers.first
        if let controller {
            controller.openURL(url)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            WindowManager.shared.createBrowserWindow(url: url, title: url.host ?? "Browser")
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
            sessionLog("AppDelegate: bringing existing windows to front")
            for controller in WindowController.allControllers {
                if let window = controller.window, window.isVisible, window.isOnActiveSpace {
                    window.makeKeyAndOrderFront(nil)
                }
            }
        } else {
            sessionLog("AppDelegate: no visible window on current Space, creating new window")
            WindowManager.shared.createWindow()
        }

        return false
    }

    func installCLI() {
        let fm = FileManager.default
        let binDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        let link = binDir.appendingPathComponent("ds")
        let target = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/ds")

        try? fm.createDirectory(at: binDir, withIntermediateDirectories: true)

        if let existing = try? fm.destinationOfSymbolicLink(atPath: link.path),
           existing == target.path {
            return
        }

        try? fm.removeItem(at: link)
        try? fm.createSymbolicLink(at: link, withDestinationURL: target)
    }
}

@main
struct DeepscapeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    /// Observed so the Layout menu's Undo/Redo enable/disable track the app-wide history.
    @StateObject private var layoutHistory = AppLayoutHistory.shared
    /// Observed so the "Register as Default Browser…" item hides once Deepscape is the default.
    @StateObject private var defaultBrowser = DefaultBrowserStatus.shared
    /// Observed so the "Allow Notifications…" item hides once macOS notifications are authorized.
    @StateObject private var notifications = SystemNotificationForwarder.shared

    /// The window controller for the current key window, used by menu commands.
    static func keyController() -> WindowController? {
        WindowController.allControllers.first { $0.window === NSApp.keyWindow }
    }

    var body: some Scene {
        Settings { EmptyView() }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button {
                    WindowManager.shared.createBrowserWindow(url: URL(string: "deepscape://settings"), title: "Settings")
                } label: {
                    Label("Settings\u{2026}", systemImage: "gear")
                }
                .keyboardShortcut(",")

                if !defaultBrowser.isDefault {
                    Button {
                        AppDelegate.shared.registerAsDefaultBrowser()
                    } label: {
                        Label("Register as Default Browser\u{2026}", systemImage: "globe")
                    }
                }

                if notifications.showAllowNotificationsItem {
                    Button {
                        SystemNotificationForwarder.shared.requestOrOpenSettings()
                    } label: {
                        Label("Allow Notifications\u{2026}", systemImage: "bell")
                    }
                }
            }
            CommandGroup(replacing: .appInfo) {
                Button {
                    let theme = AppSettings.shared.globalTheme
                    AboutWindowController.shared.show(
                        appearance: theme.appearance!,
                        bgColor: theme.bg,
                        fgColor: theme.fg,
                        secondaryFgColor: theme.fg.opacity(0.5),
                        linkColor: theme.color("colors.link")
                    )
                } label: {
                    Label("About Deepscape", systemImage: "info.circle")
                }

                Button {
                    Updater.shared.checkForUpdates(userInitiated: true)
                } label: {
                    Label("Check for Updates\u{2026}", systemImage: "arrow.up.arrow.down")
                }

                Button {
                    ProcessMonitorWindowController.shared.show()
                } label: {
                    Label("Show Processes", systemImage: "cpu")
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("New Window") {
                    WindowManager.shared.createWindow()
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut("n")

                Button("New Privacy Window") {
                    WindowManager.shared.createPrivacyWindow()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("New Tab") {
                    guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }) else { return }
                    controller.addTab(to: controller.activeGroup)
                }
                .keyboardShortcut("t")

                Divider()

                Button("New Browser Window (􀪗 B)") {
                    WindowManager.shared.createBrowserWindow()
                }

                Button("New Terminal Window (􀪗 T)") {
                    WindowManager.shared.createTerminalWindow()
                }
            }
            CommandGroup(before: .toolbar) {
                Button("Reload Tab") {
                    guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }),
                          let tabID = controller.selectedTabID else { return }
                    controller.reloadTab(id: tabID)
                }
                .keyboardShortcut("r")

                Button("Reload from Origin") {
                    guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }),
                          let tabID = controller.selectedTabID else { return }
                    controller.reloadFromOriginTab(id: tabID)
                }
                .keyboardShortcut("r", modifiers: [.command, .option])

                Button("Recycle Tab") {
                    guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }),
                          let tabID = controller.selectedTabID else { return }
                    controller.recycleTab(id: tabID)
                }
                .keyboardShortcut("r", modifiers: [.command, .control])

                Divider()

                Button("Zoom In") {
                    guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }) else { return }
                    controller.zoomCommand = ZoomCommand(kind: .zoomIn)
                }
                .keyboardShortcut("=")

                Button("Zoom Out") {
                    guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }) else { return }
                    controller.zoomCommand = ZoomCommand(kind: .zoomOut)
                }
                .keyboardShortcut("-")

                Button("Actual Size") {
                    guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }) else { return }
                    controller.zoomCommand = ZoomCommand(kind: .reset)
                }
                .keyboardShortcut("0")

                Divider()
            }
            CommandGroup(after: .pasteboard) {
                // "Paste and Match Style" (⇧⌘V): dispatch pasteAsPlainText: down the responder
                // chain so the focused view handles it. A focused WKWebView implements this (WebKit's
                // WKWebViewMac.mm maps it to the PasteAsPlainText edit command), pasting the
                // clipboard's plain string with formatting dropped; sendAction is a no-op when no
                // responder can paste. Declared via SwiftUI .commands so it survives SwiftUI's menu
                // rebuilds — a one-off AppKit insertion into the Edit menu does not.
                Button {
                    NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil)
                } label: {
                    Label("Paste and Match Style", systemImage: "document.on.clipboard")
                }
                .keyboardShortcut("v", modifiers: [.command, .option, .shift])
            }
            CommandGroup(after: .textEditing) {
                Button("Find\u{2026}") {
                    guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }) else { return }
                    controller.findCommand = FindCommand(kind: .show)
                }
                .keyboardShortcut("f")

                Button("Find Next") {
                    guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }) else { return }
                    controller.findCommand = FindCommand(kind: .next)
                }
                .keyboardShortcut("g")

                Button("Find Previous") {
                    guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }) else { return }
                    controller.findCommand = FindCommand(kind: .previous)
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])

                Button("Use Selection for Find") {
                    guard let controller = WindowController.allControllers.first(where: { $0.window === NSApp.keyWindow }) else { return }
                    controller.findCommand = FindCommand(kind: .useSelection)
                }
                .keyboardShortcut("e")
            }
            CommandMenu("Layout") {
                Button("Undo (􀪗 Z)") { layoutHistory.undo() }
                    .disabled(!layoutHistory.canUndo)
                Button("Redo (􀪗 ⇧Z)") { layoutHistory.redo() }
                    .disabled(!layoutHistory.canRedo)
                Divider()
                Menu("Session") {
                    Button("Export\u{2026}") { SessionManager.shared.exportSession() }
                    Button("Import\u{2026}") { SessionManager.shared.importSession() }
                }
                Menu("Window") {
                    Button("Export\u{2026}") { Self.keyController()?.exportWindowLayout() }
                    Button("Import\u{2026}") { Self.keyController()?.importWindowLayout() }
                    Divider()
                    Button("Copy") { Self.keyController()?.copyWindowLayout() }
                    Button("Paste") { Self.keyController()?.pasteWindowLayout() }
                }
                Menu("Current Tab") {
                    Button("Export\u{2026}") { Self.keyController()?.exportCurrentTabLayout() }
                    Button("Import\u{2026}") { Self.keyController()?.importTabLayout() }
                    Divider()
                    Button("Copy") { Self.keyController()?.copyCurrentTabLayout() }
                    Button("Paste") { Self.keyController()?.pasteTabLayout() }
                }
                Divider()
                Button("Show Tree") { LayoutTreeWindowController.shared.show() }
            }
            CommandGroup(after: .windowArrangement) {
                Button("Toggle Window Zoom (􀪗 Enter)") {
                    guard let keyWindow = NSApp.keyWindow,
                          let controller = WindowController.allControllers.first(where: { $0.window === keyWindow })
                    else { return }
                    controller.toggleZoom()
                }
            }
            CommandGroup(replacing: .help) {
                Button("Preview Theme") {
                    WindowManager.shared.createBrowserWindow(url: URL(string: "deepscape://theme-preview"), title: "Theme Preview")
                }
            }
            CommandGroup(replacing: .appTermination) {
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Label("Quit Deepscape", systemImage: "xmark.rectangle")
                }
            }
        }
    }
}
