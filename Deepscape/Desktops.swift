//
//  Desktops.swift
//  Deepscape
//
//  macOS desktops (Spaces) through the private SkyLight calls — there is no public API for
//  them. Shared with the `ds` target, so `ds list desktops` / `ds list windows` name desktops
//  by the same UUID a window placement records.
//

import AppKit

/// One desktop as the window server reports it.
struct Desktop {
    /// The window server's id for the desktop. Not stable — it can change within a session
    /// (e.g. across a display reconnect) — so persist `uuid` and look this up from it.
    let spaceID: UInt64
    /// Stable across reboots: macOS persists it in `com.apple.spaces.plist`. Empty for some
    /// system-created desktops on older macOS versions.
    let uuid: String
    /// 1-based position across all displays, matching Mission Control's "Desktop N".
    let number: Int
    /// The UUID of the display the desktop belongs to, or `Desktops.sharedDisplayIdentifier`.
    let displayIdentifier: String
    /// A full-screen app's space. Its UUID is minted anew each time the app goes full screen.
    let isFullscreen: Bool
    /// The desktop currently shown on its display.
    let isCurrent: Bool

    /// Whether the desktop belongs to the display with UUID `display`.
    func belongs(toDisplay display: String?) -> Bool {
        displayIdentifier == Desktops.sharedDisplayIdentifier || displayIdentifier == display
    }
}

enum Desktops {
    /// The display identifier every desktop carries when "Displays have separate Spaces" is
    /// off: desktops then span all displays.
    static let sharedDisplayIdentifier = "Main"

    private typealias ConnectionID = Int32
    private typealias MainConnectionIDFunc = @convention(c) () -> ConnectionID
    private typealias CopyManagedDisplaySpacesFunc = @convention(c) (ConnectionID) -> Unmanaged<CFArray>?
    private typealias CopySpacesForWindowsFunc = @convention(c) (ConnectionID, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias AddRemoveWindowsFunc = @convention(c) (ConnectionID, CFArray, CFArray) -> Void

    /// Resolved lazily with `dlsym`, so a symbol missing on some macOS version disables the
    /// feature instead of failing to launch.
    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    private static func symbol<T>(_ name: String) -> T? {
        guard let skyLight, let pointer = dlsym(skyLight, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    private static let mainConnectionID: MainConnectionIDFunc? = symbol("SLSMainConnectionID")
    private static let copyManagedDisplaySpaces: CopyManagedDisplaySpacesFunc? = symbol("SLSCopyManagedDisplaySpaces")
    private static let copySpacesForWindows: CopySpacesForWindowsFunc? = symbol("SLSCopySpacesForWindows")
    private static let addWindowsToSpaces: AddRemoveWindowsFunc? = symbol("SLSAddWindowsToSpaces")
    private static let removeWindowsFromSpaces: AddRemoveWindowsFunc? = symbol("SLSRemoveWindowsFromSpaces")

    private static var connection: ConnectionID? {
        guard let id = mainConnectionID?(), id != 0 else { return nil }
        return id
    }

    /// Every desktop, grouped by display in the window server's order.
    static func all() -> [Desktop] {
        guard let connection, let copy = copyManagedDisplaySpaces,
              let displays = copy(connection)?.takeRetainedValue() as? [[String: Any]] else { return [] }
        var desktops: [Desktop] = []
        for display in displays {
            let displayIdentifier = display["Display Identifier"] as? String ?? ""
            let currentID = (display["Current Space"] as? [String: Any])?["id64"] as? UInt64
            for space in display["Spaces"] as? [[String: Any]] ?? [] {
                let spaceID = space["id64"] as? UInt64 ?? 0
                desktops.append(Desktop(
                    spaceID: spaceID,
                    uuid: space["uuid"] as? String ?? "",
                    number: desktops.count + 1,
                    displayIdentifier: displayIdentifier,
                    isFullscreen: space["type"] as? Int == 4,
                    isCurrent: spaceID == currentID
                ))
            }
        }
        return desktops
    }

    /// The ids of the desktops window `windowNumber` is on — any process's window. Empty for a
    /// window not ordered in, and briefly for one just ordered in: the window server assigns
    /// its desktop asynchronously.
    static func spaceIDs(forWindow windowNumber: Int) -> [UInt64] {
        guard let connection, let copy = copySpacesForWindows else { return [] }
        // 0x7: current, other and user desktops — every desktop, not just the visible ones.
        let windows = [NSNumber(value: windowNumber)] as CFArray
        return copy(connection, 0x7, windows)?.takeRetainedValue() as? [UInt64] ?? []
    }

    /// Put this process's window `windowNumber` on desktop `spaceID` alone, without switching
    /// to that desktop. Returns false when the calls are unavailable.
    @discardableResult
    static func moveWindow(_ windowNumber: Int, toSpace spaceID: UInt64) -> Bool {
        guard let connection, let add = addWindowsToSpaces, let remove = removeWindowsFromSpaces
        else { return false }
        let windows = [NSNumber(value: windowNumber)] as CFArray
        let others = spaceIDs(forWindow: windowNumber).filter { $0 != spaceID }
        add(connection, windows, [NSNumber(value: spaceID)] as CFArray)
        if !others.isEmpty { remove(connection, windows, others.map { NSNumber(value: $0) } as CFArray) }
        return true
    }
}
