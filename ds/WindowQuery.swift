import AppKit
import CoreGraphics

struct WindowEntry {
    let windowID: CGWindowID
    let appName: String
    let bundleID: String
    let title: String
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    let isOnScreen: Bool
}

enum WindowQuery {
    /// Returns `nil` when Screen Recording permission is missing.
    static func allWindows(onScreenOnly: Bool = true) -> [(space: Int, windows: [WindowEntry])]? {
        // Build PID → bundle ID lookup
        var pidToBundleID: [pid_t: String] = [:]
        var pidToAppName: [pid_t: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            if let bid = app.bundleIdentifier {
                pidToBundleID[app.processIdentifier] = bid
            }
            if let name = app.localizedName {
                pidToAppName[app.processIdentifier] = name
            }
        }

        // Build space ID → sequential desktop number mapping (global across displays)
        let spaceIDToNumber = Dictionary(Desktops.all().map { ($0.spaceID, $0.number) },
                                         uniquingKeysWith: { first, _ in first })

        // Enumerate windows
        let listOption: CGWindowListOption = onScreenOnly
            ? [.optionOnScreenOnly, .excludeDesktopElements]
            : [.optionAll, .excludeDesktopElements]
        guard let windowList = CGWindowListCopyWindowInfo(
            listOption,
            kCGNullWindowID
        ) as? [[CFString: Any]] else {
            return nil
        }

        // Detect missing Screen Recording permission: without it, macOS
        // returns windows but redacts all titles to nil. If there are layer-0
        // windows yet none have a title, permission is almost certainly missing.
        let layer0 = windowList.filter { ($0[kCGWindowLayer] as? Int) == 0 }
        if !layer0.isEmpty && layer0.allSatisfy({ ($0[kCGWindowName] as? String) == nil }) {
            return nil
        }

        var grouped: [Int: [WindowEntry]] = [:]

        for info in windowList {
            guard let layer = info[kCGWindowLayer] as? Int, layer == 0,
                  let title = info[kCGWindowName] as? String, !title.isEmpty,
                  let pid = info[kCGWindowOwnerPID] as? pid_t,
                  let windowID = info[kCGWindowNumber] as? CGWindowID,
                  let bounds = info[kCGWindowBounds] as? [String: Any],
                  let x = bounds["X"] as? Double,
                  let y = bounds["Y"] as? Double,
                  let w = bounds["Width"] as? Double,
                  let h = bounds["Height"] as? Double
            else { continue }

            let appName = pidToAppName[pid] ?? (info[kCGWindowOwnerName] as? String) ?? "Unknown"
            let bundleID = pidToBundleID[pid] ?? ""

            let isOnScreen = (info[kCGWindowIsOnscreen] as? Bool) ?? false

            let entry = WindowEntry(
                windowID: windowID,
                appName: appName,
                bundleID: bundleID,
                title: title,
                x: Int(x),
                y: Int(y),
                width: Int(w),
                height: Int(h),
                isOnScreen: isOnScreen
            )

            // Determine desktop number for this window
            let desktopNumber = Desktops.spaceIDs(forWindow: Int(windowID)).first
                .flatMap { spaceIDToNumber[$0] } ?? 1

            grouped[desktopNumber, default: []].append(entry)
        }

        return grouped.keys.sorted().map { (space: $0, windows: grouped[$0]!) }
    }
}
