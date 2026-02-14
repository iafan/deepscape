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
    static let openNewWindow = Notification.Name("openNewWindow")
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var isRelaunch = false
    var pendingConfig: WindowConfig?
    private var pendingOpen = false

    func applicationDidBecomeActive(_ notification: Notification) {
        DispatchQueue.main.async {
            self.isRelaunch = true
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        installCLI()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  components.host == "open" else { continue }

            let queryItems = components.queryItems ?? []
            let cwd = queryItems.first(where: { $0.name == "cwd" })?.value
            let explicitConfig = queryItems.first(where: { $0.name == "config" })?.value

            var config: WindowConfig?
            if let explicitConfig {
                config = loadConfig(at: explicitConfig)
            } else if let cwd {
                let defaultPath = (cwd as NSString).appendingPathComponent(".deepscape/config.json")
                config = loadConfig(at: defaultPath)
            }

            pendingConfig = config
            if isRelaunch {
                pendingOpen = true
                NotificationCenter.default.post(name: .openNewWindow, object: nil)
            } else {
                NotificationCenter.default.post(name: .configureCurrentWindow, object: nil)
            }
        }
    }

    /// Claim the pending open request. Returns true only once per request.
    func claimPendingOpen() -> Bool {
        guard pendingOpen else { return false }
        pendingOpen = false
        return true
    }

    /// Claim the pending config. Returns the config only once.
    func claimPendingConfig() -> WindowConfig? {
        guard let config = pendingConfig else { return nil }
        pendingConfig = nil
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
        content.onReceive(NotificationCenter.default.publisher(for: .openNewWindow)) { _ in
            guard let delegate = NSApp.delegate as? AppDelegate,
                  delegate.claimPendingOpen() else { return }
            openWindow(id: "main")
        }
    }
}

@main
struct DeepscapeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        // Disable state restoration so WindowGroup doesn't reopen previous windows
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .modifier(NewWindowListener())
        }
    }
}
