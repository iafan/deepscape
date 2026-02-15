//
//  DeepscapeApp.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) var shared: AppDelegate!

    var isRelaunch = false

    override init() {
        super.init()
        Self.shared = self
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        // Clear saved window frames so SwiftUI's scene restoration can't override
        // our Settings-based defaults on cold launch.
        let frameKeys = UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("NSWindow Frame") }
        debugLog("AppDelegate.init: found frame keys: \(frameKeys)")
        for key in frameKeys {
            debugLog("AppDelegate.init: removing \(key) = \(UserDefaults.standard.string(forKey: key) ?? "nil")")
            UserDefaults.standard.removeObject(forKey: key)
        }
        let remaining = UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("NSWindow Frame") }
        debugLog("AppDelegate.init: after cleanup, remaining frame keys: \(remaining)")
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
        ConfigSyncManager.shared.handleURL(url, isInitialLaunch: true)
    }

    // Warm start — intercepted via Apple Event handler, SwiftUI never sees it
    @objc func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        guard let urlString = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: urlString) else { return }
        NSLog("[Deepscape] handleGetURLEvent URL: %@", url.absoluteString)
        ConfigSyncManager.shared.handleURL(url)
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
                ConfigSyncManager.shared.openWindowAction = openWindow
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
        .restorationBehavior(.disabled)
        Settings {
            SettingsView()
        }
    }
}
