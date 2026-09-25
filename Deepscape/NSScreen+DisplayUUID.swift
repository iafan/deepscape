//
//  NSScreen+DisplayUUID.swift
//  Deepscape
//
//  Shared with the `ds` target, so `ds list displays` / `ds list desktops` identify displays
//  by the same UUID a window placement names.
//

import AppKit

extension NSScreen {
    /// The display's `CGDirectDisplayID`. Only valid while the display is connected, and not
    /// stable across reboots or ports — persist `displayUUID` instead.
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// The display's UUID — stable across reboots and ports, unlike its `displayID`.
    var displayUUID: String? {
        guard let displayID, let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue()
        else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
