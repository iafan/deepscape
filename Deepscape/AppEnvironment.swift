//
//  AppEnvironment.swift
//  Deepscape
//

import Foundation

/// The app's home support directory, resolved in one place so `~/.deepscape/<file>` is never
/// re-spelled at a call site (the stores, the keymap, the ghostty configs, the plugin registry,
/// the debug log all route through here).
///
/// Debug and Release deliberately share the same `~/.deepscape` directory rather than parallel
/// homes, so testing exercises live data. Files a debug run must keep to itself — window session,
/// settings, log, database, terminal configs — take a `-debug` suffix via `perBuildSupportFile`;
/// everything else (keyboard map, plugin registry) is shared. Compiled into the `ds` CLI target
/// as well, so the app and the CLI resolve the directory identically.
enum AppEnvironment {
    /// Name of the home support directory — the single knob every stored file derives from.
    static let supportDirName = ".deepscape"

    /// Whether Xcode launched this process to run unit tests in it.
    static let isHostingTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// `~/.deepscape`, created on access so a caller can append a filename and write straight away.
    /// Unit tests get a temporary folder instead, so that they can't touch the user's files.
    static var supportDir: URL {
        let parent = isHostingTests
            ? FileManager.default.temporaryDirectory.appendingPathComponent("DeepscapeTests", isDirectory: true)
            : FileManager.default.homeDirectoryForCurrentUser
        let dir = parent.appendingPathComponent(supportDirName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A named file inside the support directory, e.g. `supportFile("settings.json")`.
    static func supportFile(_ name: String) -> URL {
        supportDir.appendingPathComponent(name)
    }

    /// True in a local debug build (the `Deepscape-Debug` product). The two builds share
    /// ~/.deepscape, so this gates the few files a debug run must keep to itself — the window
    /// session above all — to avoid overwriting a stable copy's layout while testing.
    static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// A support file a debug build keeps to itself: `<base>-debug.<ext>` for a debug build,
    /// `<base>.<ext>` otherwise, both in the shared directory. For state a debug run must not
    /// share with a stable copy sitting in the same ~/.deepscape (window layout, preferences).
    static func perBuildSupportFile(_ name: String) -> URL {
        guard isDebugBuild else { return supportFile(name) }
        let ns = name as NSString
        let ext = ns.pathExtension
        let base = ns.deletingPathExtension
        return supportFile(ext.isEmpty ? "\(base)-debug" : "\(base)-debug.\(ext)")
    }

    /// The window-session file to restore from and persist to.
    static var sessionFile: URL { perBuildSupportFile("session.json") }

    /// The settings file — a debug build's preference tweaks stay out of a stable copy's.
    static var settingsFile: URL { perBuildSupportFile("settings.json") }

    /// The session log file (cleared on each launch — see `sessionLog`). A debug build writes
    /// `session-debug.log` so its trace stays separate from a stable copy's `session.log`.
    static var logFile: URL { perBuildSupportFile("session.log") }

    /// The Unix socket programs control the app through (see `AutomationServer`), present only
    /// while the `automation.enabled` setting is on.
    static var automationSocket: URL { perBuildSupportFile("ds.sock") }

    /// Call stacks of unexpected exits (see `ExitTrace`), appended across launches.
    static var exitTraceFile: URL { perBuildSupportFile("exit-trace.log") }

    /// The app's SQLite database (URL history today). A debug build uses `data-debug.db3`
    /// so its browsing doesn't fold into a stable copy's history.
    static var databaseFile: URL { perBuildSupportFile("data.db3") }

    /// First port the plugin-app pool hands out. Debug and Release use disjoint ranges
    /// (9500 vs 9100) so a debug run's plugin apps don't collide with a stable copy's
    /// listeners when both are running against the shared ~/.deepscape.
    static var pluginBasePort: Int { isDebugBuild ? 9500 : 9100 }
}
