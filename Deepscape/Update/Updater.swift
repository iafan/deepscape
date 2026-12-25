//
//  Updater.swift
//  Deepscape
//
//  A minimal, in-house self-updater (no Sparkle). User-initiated via "Check for Updates…":
//    1. Fetch the channel manifest and compare its build to the running build (git commit count).
//    2. If newer, reuse a matching cached download or fetch the zip (with progress).
//    3. Verify the zip's Ed25519 signature with CryptoKit against the embedded public key.
//    4. Offer "Install now / Cancel" — install hands off to UpdateInstaller.
//
//  Cache is a strict single slot (Deepscape.zip + Deepscape.manifest.json), always overwritten, so
//  downloads never accumulate. The manifest's signature is the tamper-proof binding that the cached
//  zip really corresponds to it.
//

import AppKit
import CryptoKit
import Foundation
import SwiftUI

@MainActor
final class Updater {
    static let shared = Updater()
    private init() {}

    // MARK: Configuration

    /// Raw 32-byte Ed25519 public key, base64. Generated once by `node scripts/gen-update-keys.mjs`;
    /// the matching private key (~/.deepscape-release/update-private-key.pem) signs each release.
    private static let publicKeyBase64 = "gAlpF2FysH3lDtzOlCa5ImBbkNMVsiYHOaEC+6DR74g="

    /// Resolved per check from the `updateChannel` setting, so switching channels takes effect on
    /// the next "Check for Updates…" without relaunching.
    private var channel: UpdateChannel { UpdateChannel(setting: AppSettings.shared.updateChannel.stringValue) }
    private let progress = ThemedProgressPanel()
    private var isChecking = false
    /// The open message dialog (up to date, ready to install, error), if any.
    private weak var dialog: NSWindow?

    // MARK: Cache paths (single slot)

    private var cacheDir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let id = Bundle.main.bundleIdentifier ?? "Deepscape"
        return base.appendingPathComponent(id, isDirectory: true).appendingPathComponent("Updates", isDirectory: true)
    }
    private var cachedZipURL: URL { cacheDir.appendingPathComponent("Deepscape.zip") }
    private var cachedManifestURL: URL { cacheDir.appendingPathComponent("Deepscape.manifest.json") }

    // MARK: Entry point

    /// Check for updates. `userInitiated` reserved for a future silent/background mode; today it's
    /// always true (the menu item). A check lasts until its last dialog is answered; asking again
    /// before that brings its window forward, since it may be buried under the app's other windows.
    func checkForUpdates(userInitiated: Bool = true) {
        guard !isChecking else {
            bringForward()
            return
        }
        isChecking = true
        Task {
            await runCheck()
            isChecking = false
        }
    }

    private func runCheck() async {
        do {
            sessionLog("Updater: checking \(channel.manifestURL.absoluteString)")
            let remote = try await fetchRemoteManifest()
            let localBuild = Int(BuildInfo.build) ?? 0

            guard remote.build > localBuild else {
                sessionLog("Updater: up to date (local \(localBuild) >= remote \(remote.build))")
                await showUpToDate()
                return
            }
            sessionLog("Updater: update available (local \(localBuild) < remote \(remote.build))")

            // Reuse a matching, still-valid cached download.
            if let cached = cachedManifest(),
               cached.build == remote.build,
               verifyCachedZip(against: cached) {
                sessionLog("Updater: reusing cached download for build \(cached.build)")
                await promptInstall(cached)
                return
            }

            // Fresh download (manifest first, then delete old zip, then download — see plan).
            try await downloadAndCache(remote)
            await promptInstall(remote)
        } catch {
            sessionLog("Updater: error \(error)")
            progress.hide()
            await showError(error)
        }
    }

    // MARK: Networking

    private func fetchRemoteManifest() async throws -> UpdateManifest {
        var request = URLRequest(url: channel.manifestURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw UpdateError.badResponse
        }
        return try JSONDecoder().decode(UpdateManifest.self, from: data)
    }

    private func downloadAndCache(_ manifest: UpdateManifest) async throws {
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        // (a) Overwrite the cached manifest with the fresh one.
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: cachedManifestURL, options: .atomic)

        // (b) Delete any old zip so we never keep a stale copy alongside the new manifest.
        try? FileManager.default.removeItem(at: cachedZipURL)

        // (c) Download the zip with progress.
        progress.show(title: "Downloading new version…")
        progress.update(status: "Starting…", progress: nil)

        let panel = progress
        let downloader = FileDownloader { fraction, received, total in
            // Runs on the main actor (see FileDownloader).
            let status: String
            if total > 0 {
                let fmt = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
                let totalStr = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                status = "\(fmt) of \(totalStr)"
            } else {
                status = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
            }
            panel.update(status: status, progress: fraction)
        }
        let tempFile = try await downloader.download(manifest.zipURL)
        try? FileManager.default.removeItem(at: cachedZipURL)
        try FileManager.default.moveItem(at: tempFile, to: cachedZipURL)

        // (d) Verify before we ever offer to install.
        progress.update(status: "Verifying…", progress: nil)
        guard verifyCachedZip(against: manifest) else {
            try? FileManager.default.removeItem(at: cachedZipURL)
            try? FileManager.default.removeItem(at: cachedManifestURL)
            throw UpdateError.signatureMismatch
        }
        progress.hide()
    }

    // MARK: Cache / verification

    private func cachedManifest() -> UpdateManifest? {
        guard let data = try? Data(contentsOf: cachedManifestURL) else { return nil }
        return try? JSONDecoder().decode(UpdateManifest.self, from: data)
    }

    /// Verify the cached `Deepscape.zip`'s Ed25519 signature (from `manifest`) against the embedded
    /// public key. This is the binding that the cached zip really is the build the manifest names.
    private func verifyCachedZip(against manifest: UpdateManifest) -> Bool {
        guard let zipData = try? Data(contentsOf: cachedZipURL) else { return false }
        return Self.verify(zipData: zipData, signatureBase64: manifest.signature)
    }

    private static func verify(zipData: Data, signatureBase64: String) -> Bool {
        guard let sig = Data(base64Encoded: signatureBase64),
              let pub = Data(base64Encoded: publicKeyBase64),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: pub) else {
            return false
        }
        return key.isValidSignature(sig, for: zipData)
    }

    // MARK: UI

    /// Present an update prompt and await its answer, keeping its window in `dialog` meanwhile.
    /// Update prompts are app-level, not tied to any particular document window: `on: nil` gives
    /// each one its own independent, centered window (via SheetPresenter), rather than latching onto
    /// whatever window happens to be frontmost — an About box, a tool window — the way attaching
    /// them as a sheet on the key window would.
    private func presentDialog<Result>(
        _ content: @escaping (@escaping (Result) -> Void) -> MessageSheet
    ) async -> Result {
        defer { dialog = nil }
        return await SheetPresenter.present(on: nil, onOpen: { self.dialog = $0 }, content)
    }

    /// Raise whichever window the running check is showing. The initial manifest fetch has none.
    private func bringForward() {
        if let dialog {
            NSApp.activate(ignoringOtherApps: true)
            dialog.makeKeyAndOrderFront(nil)
        } else {
            progress.bringForward()
        }
    }

    private func showUpToDate() async {
        await presentDialog { (finish: @escaping (()) -> Void) in
            MessageSheet(title: "You're using the latest version.",
                         detail: BuildDescriptor.current.multilineString,
                         onConfirm: { _ in finish(()) })
        }
    }

    private func promptInstall(_ manifest: UpdateManifest) async {
        var info = manifest.descriptor.multilineString
        if let notes = manifest.notes, !notes.isEmpty {
            info += "\n\n" + notes
        }
        let install: Bool = await presentDialog { finish in
            MessageSheet(title: "A new version is ready to install.",
                         detail: info, confirmTitle: "Install now", cancelTitle: "Cancel",
                         onConfirm: { _ in finish(true) }, onCancel: { finish(false) })
        }
        guard install else { return }

        progress.show(title: "Installing…")
        progress.update(status: "Preparing…", progress: nil)
        do {
            try UpdateInstaller.install(zipAt: cachedZipURL)
            // UpdateInstaller quits the app; control won't return here in practice.
        } catch {
            progress.hide()
            await showError(error)
        }
    }

    private func showError(_ error: Error) async {
        let message = (error as? UpdateError)?.message ?? error.localizedDescription
        await presentDialog { (finish: @escaping (()) -> Void) in
            MessageSheet(title: "Couldn't check for updates.", message: message, kind: .error,
                         onConfirm: { _ in finish(()) })
        }
    }
}

// MARK: - Errors

enum UpdateError: Error {
    case badResponse
    case signatureMismatch
    case unzipFailed
    case helperMissing

    var message: String {
        switch self {
        case .badResponse: return "The update server returned an unexpected response."
        case .signatureMismatch: return "The downloaded update failed signature verification and was discarded."
        case .unzipFailed: return "The downloaded update could not be unpacked."
        case .helperMissing: return "The updater helper is missing from the app bundle."
        }
    }
}

// MARK: - Download helper

/// A URLSession download with progress, bridged to async/await. The download-task delegate is
/// `nonisolated` (URLSession calls it on a background queue); progress is marshalled to the main actor
/// so it can drive the UI panel. The delegate hands us a temp file that's deleted once the callback
/// returns, so we move it to a stable temp path before resuming the continuation.
private final class FileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    typealias ProgressHandler = @MainActor @Sendable (_ fraction: Double?, _ received: Int64, _ total: Int64) -> Void

    private let onProgress: ProgressHandler
    private var continuation: CheckedContinuation<URL, Error>?

    init(onProgress: @escaping ProgressHandler) {
        self.onProgress = onProgress
    }

    func download(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            session.downloadTask(with: url).resume()
        }
    }

    nonisolated func urlSession(_ session: URLSession,
                                downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        let total = totalBytesExpectedToWrite
        let fraction = total > 0 ? Double(totalBytesWritten) / Double(total) : nil
        let handler = onProgress
        Task { @MainActor in
            handler(fraction, totalBytesWritten, total)
        }
    }

    nonisolated func urlSession(_ session: URLSession,
                                downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        // Move synchronously before returning — the system deletes `location` afterwards.
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("ds-update-\(UUID().uuidString).zip")
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            continuation?.resume(returning: dest)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
        session.finishTasksAndInvalidate()
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            continuation?.resume(throwing: error)
            continuation = nil
            session.finishTasksAndInvalidate()
        }
    }
}
