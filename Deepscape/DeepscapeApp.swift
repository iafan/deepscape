//
//  DeepscapeApp.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

struct WindowConfig: Codable {
    struct TabConfig: Codable {
        var title: String
        var url: URL
    }
    struct WindowFrame: Codable {
        var x: Double?
        var y: Double?
        var width: Double?
        var height: Double?
    }
    var tabs: [TabConfig]?
    var window: WindowFrame?
    var alwaysOnTop: Bool?
    var compactToolbar: Bool?
    var toolbarHidden: Bool?
    var trafficLightsHidden: Bool?
}

extension Notification.Name {
    static let configureCurrentWindow = Notification.Name("configureCurrentWindow")
}

class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) var shared: AppDelegate!

    var isRelaunch = false
    var pendingConfig: WindowConfig?
    var pendingConfigPath: String?
    var openWindowAction: OpenWindowAction?

    override init() {
        super.init()
        Self.shared = self
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        DispatchQueue.main.async {
            if !self.isRelaunch {
                self.isRelaunch = true
                // Register Apple Event handler after cold start completes,
                // so all subsequent (warm-start) URL events are intercepted
                // before SwiftUI can auto-create windows for them
                NSAppleEventManager.shared().setEventHandler(
                    self,
                    andSelector: #selector(self.handleGetURLEvent(_:withReply:)),
                    forEventClass: AEEventClass(kInternetEventClass),
                    andEventID: AEEventID(kAEGetURL)
                )
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        installCLI()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        false
    }

    // Cold start — URL flows through normal NSApplication/SwiftUI processing
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        NSLog("[Deepscape] application(_:open:) URL: %@", url.absoluteString)

        let (config, effectiveConfigPath) = parseURL(url)
        pendingConfig = config
        pendingConfigPath = effectiveConfigPath
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSLog("[Deepscape] Posting configureCurrentWindow")
            NotificationCenter.default.post(name: .configureCurrentWindow, object: nil)
        }
    }

    // Warm start — intercepted via Apple Event handler, SwiftUI never sees it
    @objc func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        guard let urlString = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: urlString) else { return }
        NSLog("[Deepscape] handleGetURLEvent URL: %@", url.absoluteString)

        let (config, effectiveConfigPath) = parseURL(url)

        // 1. Same config path → bring matching window to front
        if let effectiveConfigPath, let manager = findMatchingWindow(configPath: effectiveConfigPath) {
            NSLog("[Deepscape] Found matching window for %@, activating", effectiveConfigPath)
            manager.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // 2. Try to find a blank window
        if let blankManager = findBlankWindow() {
            if let config {
                NSLog("[Deepscape] Found blank window, applying config")
                blankManager.configPath = effectiveConfigPath
                blankManager.apply(config)
            } else {
                NSLog("[Deepscape] Found blank window, activating")
            }
            blankManager.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // 3. No reuse candidate → create new window
        NSLog("[Deepscape] No reuse candidate, creating new window")
        pendingConfig = config
        pendingConfigPath = effectiveConfigPath
        openWindowAction?(id: "main")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSLog("[Deepscape] Posting configureCurrentWindow")
            NotificationCenter.default.post(name: .configureCurrentWindow, object: nil)
        }
    }

    private func parseURL(_ url: URL) -> (config: WindowConfig?, effectiveConfigPath: String?) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host == "open" else {
            NSLog("[Deepscape] Ignoring URL (not deepscape://open)")
            return (nil, nil)
        }

        let queryItems = components.queryItems ?? []
        let cwd = queryItems.first(where: { $0.name == "cwd" })?.value
        let explicitConfig = queryItems.first(where: { $0.name == "config" })?.value
        NSLog("[Deepscape] cwd=%@, config=%@", cwd ?? "(nil)", explicitConfig ?? "(nil)")

        var configPath: String?
        var config: WindowConfig?
        if let explicitConfig {
            configPath = explicitConfig
        } else if let cwd {
            configPath = (cwd as NSString).appendingPathComponent(".deepscape/config.json")
        }

        if let configPath {
            NSLog("[Deepscape] Resolved config path: %@", configPath)
            let exists = FileManager.default.fileExists(atPath: configPath)
            NSLog("[Deepscape] Config file exists: %@", exists ? "yes" : "no")
            if exists {
                config = loadConfig(at: configPath)
                NSLog("[Deepscape] Config parsed: %@", config != nil ? "yes" : "no (decode failed)")
            }
        } else {
            NSLog("[Deepscape] No config path resolved")
        }

        let effectiveConfigPath = config != nil ? configPath : nil
        return (config, effectiveConfigPath)
    }

    private func findMatchingWindow(configPath: String) -> ToolbarMenuManager? {
        ToolbarMenuManager.allManagers.first { $0.window != nil && $0.configPath == configPath }
    }

    private func findBlankWindow() -> ToolbarMenuManager? {
        ToolbarMenuManager.allManagers.first { $0.window != nil && $0.configPath == nil && $0.tabs.isEmpty }
    }

    func claimPendingConfig() -> WindowConfig? {
        NSLog("[Deepscape] claimPendingConfig called, pendingConfig=%@", pendingConfig != nil ? "set" : "nil")
        guard let config = pendingConfig else { return nil }
        pendingConfig = nil
        pendingConfigPath = nil
        return config
    }

    private func loadConfig(at path: String) -> WindowConfig? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONDecoder().decode(WindowConfig.self, from: data)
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

struct NewWindowListener: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content
            .onAppear {
                AppDelegate.shared.openWindowAction = openWindow
            }
    }
}

@main
struct DeepscapeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .modifier(NewWindowListener())
        }
    }
}
