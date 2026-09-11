import Foundation

/// Internal command used by Deepscape's self-updater. Not shown in `ds help`.
///
/// The GUI app unpacks a verified update, then launches this command from the *new* build's copy
/// (`<newApp>/Contents/MacOS/ds`) as a detached process and quits. This command waits for the app to
/// exit, atomically swaps the new build into the app's install location, and relaunches it. Because
/// it runs from the unpacked copy — not the bundle being replaced — the swap is safe.
///
/// Usage: ds apply-update --target <installed .app> --new <unpacked .app> --caller-pid <pid>
class UpdateApplyCommand: Command {
    let name = "apply-update"
    let aliases: [String] = []
    let shortDescription = "(internal) Apply a downloaded Deepscape update"
    let longDescription = """
        Usage: ds apply-update --target <path> --new <path> --caller-pid <pid>

        Internal command used by Deepscape's self-updater. Waits for the calling
        app (--caller-pid) to quit, atomically replaces the app at --target with
        the unpacked build at --new (prompting for administrator access if the
        install location isn't writable), and relaunches it.
        """

    func run(arguments: [String]) throws {
        var opts: [String: String] = [:]
        var i = 0
        while i + 1 < arguments.count {
            if arguments[i].hasPrefix("--") {
                opts[String(arguments[i].dropFirst(2))] = arguments[i + 1]
                i += 2
            } else {
                i += 1
            }
        }

        guard let targetPath = opts["target"], let newPath = opts["new"] else {
            log("apply-update: missing --target/--new")
            exit(1)
        }
        let target = URL(fileURLWithPath: targetPath)
        let newApp = URL(fileURLWithPath: newPath)
        let callerPID = opts["caller-pid"].flatMap { pid_t($0) }

        // 1. Wait for the running app to exit so the bundle isn't in use.
        if let pid = callerPID {
            waitForExit(pid: pid, timeout: 30)
        }
        // Small grace period for the kernel to release the bundle.
        usleep(300_000)

        // 2. Swap the new build into place.
        do {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: newApp)
            log("apply-update: swapped \(target.path)")
            stripQuarantine(target)
        } catch {
            log("apply-update: direct swap failed (\(error)); trying with admin privileges")
            if !swapWithAdmin(from: newApp, to: target) {
                log("apply-update: admin swap failed or was cancelled")
                relaunch(target) // relaunch the old copy so the user isn't left with nothing
                exit(1)
            }
            log("apply-update: swapped \(target.path) with admin privileges")
        }

        // 3. Relaunch and clean up the staging dir.
        relaunch(target)
        try? FileManager.default.removeItem(at: newApp.deletingLastPathComponent())
        exit(0)
    }

    // MARK: - Helpers

    private func waitForExit(pid: pid_t, timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if kill(pid, 0) != 0 { return } // ESRCH: process is gone
            usleep(200_000)
        }
    }

    private func stripQuarantine(_ app: URL) {
        // Harmless since the bundle is notarized + stapled; avoids any first-launch friction.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        p.arguments = ["-dr", "com.apple.quarantine", app.path]
        try? p.run()
        p.waitUntilExit()
    }

    private func relaunch(_ app: URL) {
        // Launch as the user (never under an admin/root shell), so the app runs in the user session.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = [app.path]
        try? p.run()
        p.waitUntilExit()
    }

    /// Fallback for a non-writable install location (e.g. a standard user, or a root-owned bundle):
    /// run the swap via `osascript … with administrator privileges`, which shows the native auth
    /// dialog. Only the file swap is elevated; relaunch stays as the user.
    private func swapWithAdmin(from newApp: URL, to target: URL) -> Bool {
        let shellCmd = "/bin/rm -rf \(shellQuote(target.path)) && /usr/bin/ditto \(shellQuote(newApp.path)) \(shellQuote(target.path))"
        let appleScript = "do shell script \(appleScriptQuote(shellCmd)) with administrator privileges"

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", appleScript]
        do {
            try p.run()
        } catch {
            return false
        }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    private func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func appleScriptQuote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private func log(_ message: String) {
        // Best-effort append to the same debug log the app uses, since this runs detached.
        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".deepscape/debug.log")
        let line = "\(ISO8601DateFormatter().string(from: Date())) ds apply-update: \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }
}
