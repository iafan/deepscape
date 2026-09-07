//
//  DeepscapeApp.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) var shared: AppDelegate!

    /// Set to true once `application(_:open:)` fires (cold-start URL).
    private var coldStartHandledURL = false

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

        // Register Apple Event handler for warm-start URL events
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReply:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )


        // Defer blank window creation so `application(_:open:)` runs first
        DispatchQueue.main.async {
            if !self.coldStartHandledURL {
                // Restore last session's windows; only fall back to a blank window when
                // there's nothing to restore.
                if !SessionManager.shared.restoreIfNeeded() {
                    WindowManager.shared.createWindow()
                }
            }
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

    func applicationWillTerminate(_ notification: Notification) {
        // Snapshot the still-open windows before they close during quit, so the session
        // persists across relaunch.
        SessionManager.shared.prepareForTermination()
    }

    // Cold start — URL arrives before applicationDidFinishLaunching completes
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        debugLog("AppDelegate: application(_:open:) URL: \(url.absoluteString)")
        coldStartHandledURL = true
        routeURL(url)
    }

    // Warm start — intercepted via Apple Event handler
    @objc func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        guard let urlString = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: urlString) else { return }
        debugLog("AppDelegate: handleGetURLEvent URL: \(url.absoluteString)")
        routeURL(url)
    }

    private func routeURL(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        switch components.host {
        case "open":
            ConfigSyncManager.shared.handleOpen(url)
        case "close":
            ConfigSyncManager.shared.handleClose(url)
        case "quit":
            debugLog("AppDelegate: received quit URL")
            NSApp.terminate(nil)
        case "request-screen-recording-permissions":
            debugLog("AppDelegate: requesting screen recording permissions")
            CGRequestScreenCaptureAccess()
        default:
            debugLog("AppDelegate: unknown URL host: \(components.host ?? "nil")")
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        debugLog("AppDelegate: applicationShouldHandleReopen hasVisibleWindows=\(flag)")

        // Check if any Deepscape window is visible on the active Space
        let visibleOnCurrentSpace = WindowController.allControllers.contains { controller in
            guard let window = controller.window else { return false }
            return window.isVisible && window.isOnActiveSpace
        }

        if visibleOnCurrentSpace {
            debugLog("AppDelegate: bringing existing windows to front")
            for controller in WindowController.allControllers {
                if let window = controller.window, window.isVisible, window.isOnActiveSpace {
                    window.makeKeyAndOrderFront(nil)
                }
            }
        } else {
            debugLog("AppDelegate: no visible window on current Space, creating new window")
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

    /// The window controller for the current key window, used by menu commands.
    static func keyController() -> WindowController? {
        WindowController.allControllers.first { $0.window === NSApp.keyWindow }
    }

    var body: some Scene {
        Settings { EmptyView() }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button {
                    let config = WindowConfig(scene: .group(.init(children: [
                        .surface(.init(title: "Settings", kind: .browser, currentUrl: URL(string: "deepscape://settings")))
                    ])))
                    WindowManager.shared.createWindow(config: config)
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Settings\u{2026}", systemImage: "gear")
                }
                .keyboardShortcut(",")
            }
            CommandGroup(replacing: .appInfo) {
                Button {
                    let isLight = AppSettings.shared.style.stringValue == "light"
                    AboutWindowController.shared.show(
                        appearance: NSAppearance(named: isLight ? .aqua : .darkAqua)!,
                        bgColor: AppSettings.shared.themeColor("colors.bg"),
                        fgColor: AppSettings.shared.themeColor("colors.fg"),
                        secondaryFgColor: AppSettings.shared.themeColor("colors.fg").opacity(0.5),
                        linkColor: AppSettings.shared.themeColor("colors.link")
                    )
                } label: {
                    Label("About Deepscape", systemImage: "info.circle")
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("New Window") {
                    WindowManager.shared.createWindow()
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut("n")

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
                    let config = WindowConfig(scene: .group(.init(children: [
                        .surface(.init(title: "Theme Preview", kind: .browser, currentUrl: URL(string: "deepscape://theme-preview")))
                    ])))
                    WindowManager.shared.createWindow(config: config)
                    NSApp.activate(ignoringOtherApps: true)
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
