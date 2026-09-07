//
//  Surface.swift
//  Deepscape
//
//  The leaf of the pane tree: a description of a single app view (browser,
//  terminal, plugin, or the blank chooser). A `Tab` whose `pane` is `.surface`
//  renders one of these; the live NSView backing it is owned by `TabViewStore`,
//  keyed by the owning tab's id.
//

import Foundation

/// What a leaf pane shows. Value type — the live view it maps to lives in the store.
struct Surface: Equatable, Identifiable {
    /// Stable identity for this surface node. Distinct from the owning tab's id
    /// (the store keys tab-owned surfaces by the tab id); used so a surface can be
    /// a pane-tree node in its own right.
    let id: UUID
    var app: TabApp
    /// The URL a browser tab loads when it has no restored `currentUrl` — the seed set
    /// explicitly by the user (config, or the Edit dialog). Never overwritten by live
    /// navigation. Analogous to a terminal's `initialWorkingDirectory`.
    var initialUrl: URL?
    /// A browser tab's live location, snapshotted on save so a restored tab reopens where
    /// it was left (redirects and link clicks included). Preferred over `initialUrl` when
    /// present. Analogous to a terminal's `workingDirectory`; nil for a fresh tab.
    var currentUrl: URL?
    var command: String?
    /// Terminal current directory (absolute). Tracked live and persisted so a restored
    /// terminal reopens where it was left; nil falls back to the project directory /
    /// shell default. Distinct from `initialWorkingDirectory`, which is used only when a
    /// brand-new session starts.
    var workingDirectory: String?
    /// Terminal initial directory (absolute), set explicitly by the user. Used when a new
    /// session starts (including a manual command's run card); a restored session prefers
    /// its live `workingDirectory` instead. nil falls back to the project directory.
    var initialWorkingDirectory: String?
    /// When a `command` is set, whether it runs immediately. False shows a "click to run"
    /// card instead. No effect without a `command`.
    var autorun: Bool
    /// For a browser surface with a URL, whether the web view loads immediately. When false
    /// (the default), the tab shows a "click to open" card with the URL and only loads it on
    /// click/Enter — the browser analogue of a terminal's `autorun`. No effect without a URL
    /// (`browserURL == nil` shows the address chooser regardless).
    var autoOpen: Bool
    var sendSequence: [SendStep]?
    var injectScripts: [URL]
    var args: [String: String]

    /// The URL a browser surface actually loads: its restored live location if any, else
    /// the user's seed. nil means the tab has no URL yet (shows the start-pane chooser).
    var browserURL: URL? { currentUrl ?? initialUrl }

    init(id: UUID = UUID(), app: TabApp = .browser, initialUrl: URL? = nil,
         currentUrl: URL? = nil,
         command: String? = nil, workingDirectory: String? = nil,
         initialWorkingDirectory: String? = nil, autorun: Bool = false,
         autoOpen: Bool = false,
         sendSequence: [SendStep]? = nil,
         injectScripts: [URL] = [], args: [String: String] = [:]) {
        self.id = id
        self.app = app
        self.initialUrl = initialUrl
        self.currentUrl = currentUrl
        self.command = command
        self.workingDirectory = workingDirectory
        self.initialWorkingDirectory = initialWorkingDirectory
        self.autorun = autorun
        self.autoOpen = autoOpen
        self.sendSequence = sendSequence
        self.injectScripts = injectScripts
        self.args = args
    }

    init(from config: PaneConfig.SurfaceConfig) {
        self.id = UUID()
        self.app = config.kind ?? .browser
        self.initialUrl = config.initialUrl
        self.currentUrl = config.currentUrl
        self.command = config.command
        self.workingDirectory = config.workingDirectory
        self.initialWorkingDirectory = config.initialWorkingDirectory
        self.autorun = config.autorun ?? false
        self.autoOpen = config.autoOpen ?? false
        self.sendSequence = config.sendSequence
        self.injectScripts = config.injectScripts ?? []
        self.args = config.args ?? [:]
    }
}
