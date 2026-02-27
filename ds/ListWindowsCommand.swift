import Foundation

class ListWindowsCommand: Command {
    let name = "windows"
    let aliases = ["win"]
    let shortDescription = "List windows grouped by desktop"
    let longDescription = """
        Usage: ds list windows [--all] [--verbose]

        Lists on-screen windows grouped by desktop (space).
        By default only shows windows on the current screen.

        Options:
          -a, --all        Include minimized, hidden and other-desktop windows
          -v, --verbose    Show bundle IDs and window geometry
        """

    func run(arguments: [String]) throws {
        let verbose = arguments.contains("--verbose") || arguments.contains("-v")
        let all = arguments.contains("--all") || arguments.contains("-a")

        guard let groups = WindowQuery.allWindows(onScreenOnly: !all) else {
            if ProcessInfo.processInfo.environment["TERM_HOST"] == "Deepscape" {
                print("Running in Deepscape terminal, requesting Screen Recording permission for Deepscape...")
                try openURL(URL(string: "deepscape://request-screen-recording-permissions")!)
            } else {
                print("Screen Recording permission is required.")
                let terminalHint = ProcessInfo.processInfo.environment["TERM_PROGRAM"]
                    .map { " (\($0))" } ?? ""
                print("Grant access to your terminal app\(terminalHint) in:")
                print("System Settings > Privacy & Security > Screen & System Audio Recording")
            }
            exit(1)
        }

        if groups.isEmpty {
            print("No windows found.")
            return
        }

        for (index, group) in groups.enumerated() {
            if index > 0 { print("") }
            print("Desktop \(group.space)")

            // Group windows by app, sorted by app name
            let byApp = Dictionary(grouping: group.windows, by: { $0.appName })
            let sortedApps = byApp.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

            for appName in sortedApps {
                let windows = byApp[appName]!.sorted {
                    $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                if verbose {
                    let bundleSuffix = windows[0].bundleID.isEmpty ? "" : " (\(windows[0].bundleID))"
                    print("    \(appName)\(bundleSuffix)")
                } else {
                    print("    \(appName)")
                }
                for win in windows {
                    let prefix = all && !win.isOnScreen ? "      x " : "        "
                    if verbose {
                        print("\(prefix){\(win.windowID)} \(win.title) (X: \(win.x), Y: \(win.y), W: \(win.width), H: \(win.height))")
                    } else {
                        print("\(prefix){\(win.windowID)} \(win.title)")
                    }
                }
            }
        }
    }
}
