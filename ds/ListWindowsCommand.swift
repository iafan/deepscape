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

            for win in group.windows {
                if verbose {
                    let bundleSuffix = win.bundleID.isEmpty ? "" : " (\(win.bundleID))"
                    print("  {\(win.windowID)} \(win.appName)\(bundleSuffix)")
                    print("    \(win.title)")
                    print("    \(win.width)x\(win.height) at (\(win.x), \(win.y))")
                } else {
                    print("  {\(win.windowID)} [\(win.appName)] \(win.title)")
                }
            }
        }
    }
}
