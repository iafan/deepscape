//
//  UpdateManifest.swift
//  Deepscape
//
//  The JSON descriptor the self-updater fetches from R2 to learn about the latest build. One
//  manifest per channel, at a stable per-channel URL (the channel lives in the URL/folder, not in
//  the JSON). See scripts/sign-update.mjs for the producing side; docs/updates.md for the feature.
//

import Foundation

/// Update channels. Each maps to a folder on R2 holding a `manifest.json`. Adding stable/beta later
/// is just another case + folder — no client logic changes.
enum UpdateChannel {
    /// Public R2 host serving the update folders. Swap this one string if we move to a custom domain.
    /// Must match `PUBLIC_BASE_URL` in scripts/release.sh.
    static let publicBaseURL = "https://pub-3c12ebf9075f4c48986e5c8efbc87c09.r2.dev"

    case tip

    /// The channel's folder on R2 (matches `R2_CHANNEL` in scripts/release.sh).
    var folder: String {
        switch self {
        case .tip: return "tip"
        }
    }

    var manifestURL: URL {
        URL(string: "\(Self.publicBaseURL)/\(folder)/manifest.json")!
    }
}

/// Mirrors the JSON written by scripts/sign-update.mjs.
struct UpdateManifest: Codable {
    let build: Int              // git commit count; the monotonic comparison key
    let shortVersion: String    // CFBundleShortVersionString, e.g. "1.0"
    let commitSHA: String       // short SHA, e.g. "d3cbe77"
    let buildTime: String       // e.g. "Sep 10 2026 20:51"
    let hasUncommittedChanges: Bool?  // omitted from JSON when false
    let zipURL: URL             // absolute URL of the notarized zip on R2
    let signature: String       // base64 Ed25519 signature of the raw zip bytes
    let size: Int?
    let pubDate: String?
    let notes: String?

    /// The About-style descriptor for this build, so the update prompt reads like the About dialog.
    var descriptor: BuildDescriptor {
        BuildDescriptor(
            shortVersion: shortVersion,
            build: String(build),
            commitSHA: commitSHA,
            buildTime: buildTime,
            hasUncommittedChanges: hasUncommittedChanges ?? false
        )
    }
}
