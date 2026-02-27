import AppKit
import CoreGraphics

struct DesktopEntry {
    let number: Int
    let spaceID: UInt64
    let uuid: String
    let displayIdentifier: String
    let isFullscreen: Bool
    let isCurrent: Bool
}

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
    private typealias CGSConnectionID = UInt32
    private typealias CGSMainConnectionIDFunc = @convention(c) () -> CGSConnectionID
    private typealias CGSCopySpacesForWindowsFunc = @convention(c) (CGSConnectionID, UInt32, CFArray) -> CFArray?
    private typealias CGSCopyManagedDisplaySpacesFunc = @convention(c) (CGSConnectionID) -> CFArray?

    /// Returns `nil` when Screen Recording permission is missing.
    static func allWindows(onScreenOnly: Bool = true) -> [(space: Int, windows: [WindowEntry])]? {
        // Load CGS private symbols
        let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)

        func loadSym<T>(_ name: String) -> T? {
            guard let handle, let sym = dlsym(handle, name) else { return nil }
            return unsafeBitCast(sym, to: T.self)
        }

        let cgsMainConnectionID: CGSMainConnectionIDFunc? = loadSym("CGSMainConnectionID")
        let cgsCopySpacesForWindows: CGSCopySpacesForWindowsFunc? = loadSym("CGSCopySpacesForWindows")
        let cgsCopyManagedDisplaySpaces: CGSCopyManagedDisplaySpacesFunc? = loadSym("CGSCopyManagedDisplaySpaces")

        let conn: CGSConnectionID = cgsMainConnectionID?() ?? 0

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
        var spaceIDToNumber: [UInt64: Int] = [:]
        var desktopNumber = 1
        if let copySpaces = cgsCopyManagedDisplaySpaces, conn != 0,
           let displays = copySpaces(conn) as? [[String: Any]] {
            for display in displays {
                guard let spaces = display["Spaces"] as? [[String: Any]] else { continue }
                for space in spaces {
                    if let spaceID = space["id64"] as? UInt64 {
                        spaceIDToNumber[spaceID] = desktopNumber
                        desktopNumber += 1
                    }
                }
            }
        }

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
            var desktopNumber = 1
            if let copySpaces = cgsCopySpacesForWindows, conn != 0 {
                let windowIDs = [windowID] as CFArray
                if let spaceIDs = copySpaces(conn, 0x7, windowIDs) as? [UInt64],
                   let firstSpace = spaceIDs.first,
                   let number = spaceIDToNumber[firstSpace] {
                    desktopNumber = number
                }
            }

            grouped[desktopNumber, default: []].append(entry)
        }

        return grouped.keys.sorted().map { (space: $0, windows: grouped[$0]!) }
    }

    static func allDesktops() -> [DesktopEntry] {
        let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)

        func loadSym<T>(_ name: String) -> T? {
            guard let handle, let sym = dlsym(handle, name) else { return nil }
            return unsafeBitCast(sym, to: T.self)
        }

        let cgsMainConnectionID: CGSMainConnectionIDFunc? = loadSym("CGSMainConnectionID")
        let cgsCopyManagedDisplaySpaces: CGSCopyManagedDisplaySpacesFunc? = loadSym("CGSCopyManagedDisplaySpaces")

        let conn: CGSConnectionID = cgsMainConnectionID?() ?? 0
        guard let copySpaces = cgsCopyManagedDisplaySpaces, conn != 0,
              let displays = copySpaces(conn) as? [[String: Any]] else {
            return []
        }

        var results: [DesktopEntry] = []
        var number = 1

        for display in displays {
            let displayID = display["Display Identifier"] as? String ?? "unknown"
            let currentSpaceID = (display["Current Space"] as? [String: Any])?["id64"] as? UInt64
            guard let spaces = display["Spaces"] as? [[String: Any]] else { continue }

            for space in spaces {
                let spaceID = space["id64"] as? UInt64 ?? 0
                let uuid = space["uuid"] as? String ?? ""
                let type = space["type"] as? Int ?? 0

                results.append(DesktopEntry(
                    number: number,
                    spaceID: spaceID,
                    uuid: uuid,
                    displayIdentifier: displayID,
                    isFullscreen: type == 4,
                    isCurrent: spaceID == currentSpaceID
                ))
                number += 1
            }
        }

        return results
    }
}
