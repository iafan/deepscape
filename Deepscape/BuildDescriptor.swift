//
//  BuildDescriptor.swift
//  Deepscape
//
//  The canonical "which build is this" descriptor, shared by the About dialog and the
//  self-updater's prompts so both render the version identically. The About dialog feeds it
//  from `BuildInfo` (the running build); the updater feeds it from a downloaded manifest (the
//  build being offered). Keeping the formatting here is the single source of truth for the
//  three lines:
//
//      Version 1.0 (477)
//      d3cbe77 @ Sep 10 2026 20:51
//      Includes uncommitted changes      ← only when hasUncommittedChanges
//

import Foundation

struct BuildDescriptor {
    let shortVersion: String       // CFBundleShortVersionString, e.g. "1.0"
    let build: String              // git commit count, e.g. "477"
    let commitSHA: String          // short SHA, e.g. "d3cbe77" (may be empty)
    let buildTime: String          // e.g. "Sep 10 2026 20:51" (may be empty)
    let hasUncommittedChanges: Bool

    /// "Version 1.0 (477)"
    var versionLine: String { "Version \(shortVersion) (\(build))" }

    /// "d3cbe77 @ Sep 10 2026 20:51" — empty when there's no commit SHA.
    var detailLine: String {
        guard !commitSHA.isEmpty else { return "" }
        return buildTime.isEmpty ? commitSHA : "\(commitSHA) @ \(buildTime)"
    }

    /// The "Includes uncommitted changes" line only makes sense alongside a commit SHA, matching
    /// the About dialog, which nests it inside the SHA block.
    var showsUncommitted: Bool { !commitSHA.isEmpty && hasUncommittedChanges }
    var uncommittedLine: String { "Includes uncommitted changes" }

    /// All applicable lines joined with newlines, for plain-text contexts like an NSAlert's
    /// informative text.
    var multilineString: String {
        var lines = [versionLine]
        if !detailLine.isEmpty { lines.append(detailLine) }
        if showsUncommitted { lines.append(uncommittedLine) }
        return lines.joined(separator: "\n")
    }

    /// The currently running build, from the compiled-in `BuildInfo`.
    static var current: BuildDescriptor {
        BuildDescriptor(
            shortVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–",
            build: BuildInfo.commitCount,
            commitSHA: BuildInfo.commitSHA,
            buildTime: BuildInfo.buildTime,
            hasUncommittedChanges: BuildInfo.isDirty
        )
    }
}
