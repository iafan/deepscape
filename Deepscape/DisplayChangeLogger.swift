//
//  DisplayChangeLogger.swift
//  Deepscape
//

import AppKit

/// Logs display reconfigurations, sleep/wake and session lock/unlock to the session log.
/// CoreVideo's display link can wedge during a reconfiguration
/// (docs/internal/libghostty-deadlock-issue.md); `TerminalWatchdog` reports the wedge, and these
/// lines are what tie it to its trigger. Each reconfiguration logs every affected display twice:
/// once as it begins and once with the flags describing what changed.
final class DisplayChangeLogger {
    static let shared = DisplayChangeLogger()

    private var started = false
    private var observers: [NSObjectProtocol] = []

    private init() {}

    /// Begin logging. Call once, on the main thread: CoreGraphics delivers the callback on the
    /// run loop of the thread that registered it.
    func start() {
        guard !started else { return }
        started = true
        CGDisplayRegisterReconfigurationCallback(Self.reconfigured, nil)

        let events: [(Notification.Name, String)] = [
            (NSWorkspace.screensDidSleepNotification, "screens did sleep"),
            (NSWorkspace.screensDidWakeNotification, "screens did wake"),
            (NSWorkspace.willSleepNotification, "system will sleep"),
            (NSWorkspace.didWakeNotification, "system did wake"),
            (NSWorkspace.sessionDidResignActiveNotification, "session resigned active (locked or switched away)"),
            (NSWorkspace.sessionDidBecomeActiveNotification, "session became active"),
        ]
        let center = NSWorkspace.shared.notificationCenter
        observers = events.map { name, label in
            center.addObserver(forName: name, object: nil, queue: nil) { _ in
                sessionLog("DisplayChangeLogger: \(label)")
            }
        }
    }

    private static let reconfigured: CGDisplayReconfigurationCallBack = { display, flags, _ in
        let name = NSScreen.screens.first { $0.displayID == display }?.localizedName ?? "unknown"
        if flags == .beginConfigurationFlag {
            sessionLog("DisplayChangeLogger: display \(display) (\(name)) begin reconfiguration")
            return
        }
        var line = "DisplayChangeLogger: display \(display) (\(name)) \(describe(flags))"
        // A removed or disabled display has no mode or bounds worth reading.
        if !flags.contains(.removeFlag), !flags.contains(.disabledFlag) {
            let b = CGDisplayBounds(display)
            line += " — \(Int(b.width))x\(Int(b.height)) at (\(Int(b.minX)), \(Int(b.minY)))"
            if let mode = CGDisplayCopyDisplayMode(display) {
                line += String(format: ", %dx%d px @ %.0f Hz", mode.pixelWidth, mode.pixelHeight, mode.refreshRate)
            }
            if CGDisplayIsMain(display) != 0 { line += ", main" }
        }
        sessionLog(line)
    }

    private static func describe(_ flags: CGDisplayChangeSummaryFlags) -> String {
        let names: [(CGDisplayChangeSummaryFlags, String)] = [
            (.addFlag, "added"), (.removeFlag, "removed"),
            (.enabledFlag, "enabled"), (.disabledFlag, "disabled"),
            (.movedFlag, "moved"), (.setMainFlag, "became main"), (.setModeFlag, "mode changed"),
            (.mirrorFlag, "mirrored"), (.unMirrorFlag, "unmirrored"),
            (.desktopShapeChangedFlag, "desktop shape changed"),
        ]
        let matched = names.filter { flags.contains($0.0) }.map(\.1)
        return matched.isEmpty ? "changed (flags 0x\(String(flags.rawValue, radix: 16)))" : matched.joined(separator: ", ")
    }
}
