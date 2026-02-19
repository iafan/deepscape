//
//  WindowMonitor.swift
//  Deepscape
//

import Cocoa

struct WindowInfo {
    let windowID: CGWindowID
    let ownerName: String
    let ownerPID: pid_t
    let bundleID: String
    let frame: CGRect
    let spaceIDs: [UInt64]
    let isOnScreen: Bool
    let layer: Int
}

class WindowMonitor {
    static let shared = WindowMonitor()

    /// Current space ID per display UUID (multi-monitor ready).
    private(set) var currentSpaceIDs: [String: UInt64] = [:]

    /// Maps raw space IDs to sequential 1-based desktop numbers.
    private(set) var spaceIDToNumber: [UInt64: Int] = [:]

    // MARK: - Private CGS API types

    private typealias CGSConnectionID = UInt32
    private typealias CGSMainConnectionIDFunc = @convention(c) () -> CGSConnectionID
    private typealias CGSCopySpacesForWindowsFunc = @convention(c) (CGSConnectionID, UInt32, CFArray) -> CFArray?
    private typealias CGSManagedDisplayGetCurrentSpaceFunc = @convention(c) (CGSConnectionID, CFString) -> UInt64
    private typealias CGSCopyManagedDisplaySpacesFunc = @convention(c) (CGSConnectionID) -> CFArray?

    private let cgsConnection: CGSConnectionID
    private let cgsMainConnectionID: CGSMainConnectionIDFunc?
    private let cgsCopySpacesForWindows: CGSCopySpacesForWindowsFunc?
    private let cgsManagedDisplayGetCurrentSpace: CGSManagedDisplayGetCurrentSpaceFunc?
    private let cgsCopyManagedDisplaySpaces: CGSCopyManagedDisplaySpacesFunc?

    private var spaceChangeObserver: NSObjectProtocol?

    private init() {
        let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)

        func loadSym<T>(_ name: String) -> T? {
            guard let handle, let sym = dlsym(handle, name) else {
                debugLog("WindowMonitor: failed to load \(name)")
                return nil
            }
            return unsafeBitCast(sym, to: T.self)
        }

        cgsMainConnectionID = loadSym("CGSMainConnectionID")
        cgsCopySpacesForWindows = loadSym("CGSCopySpacesForWindows")
        cgsManagedDisplayGetCurrentSpace = loadSym("CGSManagedDisplayGetCurrentSpace")
        cgsCopyManagedDisplaySpaces = loadSym("CGSCopyManagedDisplaySpaces")

        if let mainConn = cgsMainConnectionID {
            cgsConnection = mainConn()
        } else {
            cgsConnection = 0
            debugLog("WindowMonitor: CGSMainConnectionID unavailable, space tracking disabled")
        }

        spaceChangeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshCurrentSpace()
        }

        refreshCurrentSpace()
        debugLog("WindowMonitor: initialized (cgsConnection=\(cgsConnection))")
    }

    deinit {
        if let observer = spaceChangeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    // MARK: - Refresh

    /// Full refresh: enumerates all windows, resolves bundle IDs, queries space IDs.
    func refresh() -> [WindowInfo] {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionAll, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            debugLog("WindowMonitor: CGWindowListCopyWindowInfo returned nil")
            return []
        }

        // Build PID → bundleID map from running apps
        let pidToBundleID: [pid_t: String] = {
            var map: [pid_t: String] = [:]
            for app in NSWorkspace.shared.runningApplications {
                if let bid = app.bundleIdentifier {
                    map[app.processIdentifier] = bid
                }
            }
            return map
        }()

        var results: [WindowInfo] = []

        for entry in windowList {
            guard let windowID = entry[kCGWindowNumber as String] as? CGWindowID,
                  let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let ownerName = entry[kCGWindowOwnerName as String] as? String,
                  let boundsDict = entry[kCGWindowBounds as String] as? [String: CGFloat],
                  let layer = entry[kCGWindowLayer as String] as? Int else {
                continue
            }

            let frame = CGRect(
                x: boundsDict["X"] ?? 0,
                y: boundsDict["Y"] ?? 0,
                width: boundsDict["Width"] ?? 0,
                height: boundsDict["Height"] ?? 0
            )
            let bundleID = pidToBundleID[ownerPID] ?? ""
            let isOnScreen = (entry[kCGWindowIsOnscreen as String] as? Bool) ?? false
            let spaceIDs = querySpaceIDs(for: windowID)

            results.append(WindowInfo(
                windowID: windowID,
                ownerName: ownerName,
                ownerPID: ownerPID,
                bundleID: bundleID,
                frame: frame,
                spaceIDs: spaceIDs,
                isOnScreen: isOnScreen,
                layer: layer
            ))
        }

        debugLog("WindowMonitor: refresh found \(results.count) windows")
        return results
    }

    /// Lightweight refresh: only updates current space ID per display.
    func refreshCurrentSpace() {
        guard let copySpaces = cgsCopyManagedDisplaySpaces,
              let getCurrentSpace = cgsManagedDisplayGetCurrentSpace,
              cgsConnection != 0 else { return }

        guard let displays = copySpaces(cgsConnection) as? [[String: Any]] else { return }

        var newCurrentSpaceIDs: [String: UInt64] = [:]
        var newSpaceIDToNumber: [UInt64: Int] = [:]

        for display in displays {
            guard let displayUUID = display["Display Identifier"] as? String,
                  let spaces = display["Spaces"] as? [[String: Any]] else { continue }

            let currentSpace = getCurrentSpace(cgsConnection, displayUUID as CFString)
            newCurrentSpaceIDs[displayUUID] = currentSpace

            for (index, space) in spaces.enumerated() {
                if let spaceID = space["id64"] as? UInt64 {
                    newSpaceIDToNumber[spaceID] = index + 1
                }
            }
        }

        currentSpaceIDs = newCurrentSpaceIDs
        spaceIDToNumber = newSpaceIDToNumber

        let spaceNumbers = newCurrentSpaceIDs.map { "\($0.key): \(newSpaceIDToNumber[$0.value] ?? 0)" }
        debugLog("WindowMonitor: refreshCurrentSpace → [\(spaceNumbers.joined(separator: ", "))]")
    }

    // MARK: - Query helpers

    func windows(forBundleID bundleID: String) -> [WindowInfo] {
        return refresh().filter { $0.bundleID == bundleID }
    }

    func windows(onSpaceID spaceID: UInt64) -> [WindowInfo] {
        return refresh().filter { $0.spaceIDs.contains(spaceID) }
    }

    // MARK: - Private

    private func querySpaceIDs(for windowID: CGWindowID) -> [UInt64] {
        guard let copySpaces = cgsCopySpacesForWindows, cgsConnection != 0 else { return [] }
        let windowIDs = [windowID] as CFArray
        // mask 0x7 = all spaces (current + others + fullscreen)
        guard let result = copySpaces(cgsConnection, 0x7, windowIDs) as? [UInt64] else { return [] }
        return result
    }
}
