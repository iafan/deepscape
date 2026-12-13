//
//  UpdateInstaller.swift
//  Deepscape
//
//  Applies a verified update. The actual swap + relaunch is done by the `ds` sister CLI running as a
//  detached process, because it must outlive this GUI app while the app bundle is replaced in place:
//
//    1. Unzip the verified cached zip into a temp dir on the same volume as the install location.
//    2. Launch the *new* build's `ds apply-update` (from the unzipped copy, so the helper runs
//       entirely outside the bundle being replaced), detached, passing our PID.
//    3. Quit this app. `ds` waits for us to exit, atomically swaps the app into place (with an admin
//       auth fallback if needed), and relaunches.
//
//  See ds/UpdateApplyCommand.swift for the helper side.
//

import AppKit
import Foundation

enum UpdateInstaller {
    /// Unzip the verified update and hand off to the detached `ds apply-update` helper, then quit.
    static func install(zipAt zipURL: URL) throws {
        let fm = FileManager.default

        // A temp dir on the same volume as the app cache (the data volume, same as /Applications),
        // so the final swap can be an atomic exchange.
        let stagingDir = zipURL.deletingLastPathComponent()
            .appendingPathComponent("apply-\(getpid())", isDirectory: true)
        try? fm.removeItem(at: stagingDir)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        // Unpack with ditto (preserves the stapled ticket, symlinks, and permissions).
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zipURL.path, stagingDir.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else { throw UpdateError.unzipFailed }

        // Find the unpacked .app.
        guard let newApp = try fm.contentsOfDirectory(at: stagingDir, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else {
            throw UpdateError.unzipFailed
        }

        let target = Bundle.main.bundleURL
        let helper = newApp.appendingPathComponent("Contents/MacOS/ds")
        guard fm.isExecutableFile(atPath: helper.path) else { throw UpdateError.helperMissing }

        sessionLog("UpdateInstaller: launching \(helper.path) apply-update → \(target.path)")

        // Launch the helper detached. A normally-terminated GUI app does not signal its children, and
        // the child reparents to launchd, so it survives our quit. Do not wait on it.
        let task = Process()
        task.executableURL = helper
        task.arguments = [
            "apply-update",
            "--target", target.path,
            "--new", newApp.path,
            "--caller-pid", String(getpid()),
        ]
        try task.run()

        // Quit — the helper takes over from here.
        AppDelegate.terminateWithoutConfirmation()
    }
}
