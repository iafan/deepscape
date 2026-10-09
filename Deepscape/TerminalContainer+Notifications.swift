//
//  TerminalContainer+Notifications.swift
//  Deepscape
//
//  Notifying when a shell command finishes. libghostty reports every finished command
//  (`GHOSTTY_ACTION_COMMAND_FINISHED`, from shell integration's prompt markers) but leaves
//  deciding whether it's worth a notification to the host — its own `notify-on-command-finish*`
//  options only feed Ghostty.app, so Deepscape applies its `terminal.notifyOnCommandFinish*`
//  settings here.
//

import Foundation

extension TerminalContainer {
    /// Notify that a command finished, if notifications are on and it ran at least
    /// `terminal.notifyOnCommandFinishAfter` seconds. Delivery goes through `onNotification`
    /// like any terminal notification, so a command finishing in the tab in view follows the
    /// Notifications settings' active-tab rule rather than a separate one here.
    ///
    /// - Parameters:
    ///   - exitCode: The command's exit status, or a negative value when the shell didn't
    ///     report one.
    ///   - duration: How long the command ran, in nanoseconds.
    func notifyCommandFinished(exitCode: Int, duration: UInt64) {
        let store = SettingsStore.shared
        guard store.bool(forKey: "terminal.notifyOnCommandFinish") else { return }
        let seconds = TimeInterval(duration) / 1_000_000_000
        guard seconds >= store.double(forKey: "terminal.notifyOnCommandFinishAfter") else { return }

        let title: String
        var details = ["Took \(Self.formatDuration(seconds))"]
        if exitCode < 0 {
            title = "Command finished"
        } else if exitCode == 0 {
            title = "Command succeeded"
        } else {
            title = "Command failed"
            details.append("exit code \(exitCode)")
        }
        // Terminal tabs carry no title of what ran, and the system banner shows only the
        // notification's own text, so the directory is what tells terminals apart.
        if let pwd = notificationPwd {
            details.append("in \(pwd)")
        }
        onNotification?(title, details.joined(separator: ", ") + ".")
    }

    /// The shell's current folder as a notification shows it, `~`-abbreviated; nil before the
    /// shell has reported one. Shared by `notifyCommandFinished` and `notifyProgramStatus`.
    var notificationPwd: String? {
        currentPwd.map { ($0 as NSString).abbreviatingWithTildeInPath }
    }

    /// A command's duration as "1h 2m 5s" / "45s", the largest units first.
    private static func formatDuration(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: seconds) ?? "\(Int(seconds))s"
    }
}
