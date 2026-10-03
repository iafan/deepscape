//
//  AppSurfaces.swift
//  Deepscape
//
//  A plugin app's manifest `surfaces` field: the declaration that lets the app's page own
//  browser panes (see `OwnedPanes`). Each content script entry pairs host patterns
//  (`match`) with the scripts injected into an owned pane's pages on those hosts (`inject`,
//  paths the app serves under its root). The union of the patterns is what the user approves
//  before the app can open its first pane.
//

import Foundation

struct AppSurfaces: Codable, Equatable {
    struct ContentScript: Codable, Equatable {
        /// Host patterns: `example.com` matches that host only; `*.example.com` matches it and
        /// every subdomain. Matched case-insensitively by the pane runtime
        /// (`resources/injected-scripts/owned-surface-runtime`).
        var match: [String]
        /// Script paths relative to the app's root (`http://127.0.0.1:<port>/<token>/`).
        var inject: [String]
    }

    var contentScripts: [ContentScript]?

    /// Every host pattern the app's scripts run on, deduplicated and sorted — the list the
    /// user approves, so its order can't make one approval look like two.
    var hosts: [String] {
        Array(Set((contentScripts ?? []).flatMap { $0.match.map { $0.lowercased() } })).sorted()
    }
}
