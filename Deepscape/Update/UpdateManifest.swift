//
//  UpdateManifest.swift
//  Deepscape
//
//  The JSON descriptor the self-updater fetches from R2 to learn about the latest build. One
//  manifest per channel, at a stable per-channel URL (the channel lives in the URL/folder, not in
//  the JSON). See scripts/sign-update.mjs for the producing side; docs/user/technical/README.md for the feature.
//

import Foundation

/// Update channels. Each maps to a folder on R2 holding a `manifest.json`. `tip` gets every release
/// (published by scripts/release.sh); `beta` gets the subset promoted into it by scripts/promote.sh.
/// The user picks one via the `updateChannel` setting; `Updater` resolves it through `init(setting:)`.
enum UpdateChannel: String {
    /// Public R2 host serving the update folders. Swap this one string if we move to a custom domain.
    /// Must match `PUBLIC_BASE_URL` in scripts/release.sh.
    static let publicBaseURL = "https://pub-3c12ebf9075f4c48986e5c8efbc87c09.r2.dev"

    case tip
    case beta

    /// The channel named by the stored setting value, falling back to `.beta`, the schema default
    /// (`updateChannel` in resources/settings/settings.json), for an empty or unrecognized string.
    /// Beta is also the channel deepscape.org offers for download, so a fresh install stays on it.
    init(setting: String) {
        self = UpdateChannel(rawValue: setting) ?? .beta
    }

    /// The channel's folder on R2 (matches `R2_CHANNEL` in scripts/release.sh, and the picker
    /// option values in resources/settings/settings.json). Equals the raw value.
    var folder: String { rawValue }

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
