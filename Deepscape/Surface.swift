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
    var url: URL?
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
    var sendSequence: [SendStep]?
    var injectScripts: [URL]
    var args: [String: String]

    init(id: UUID = UUID(), app: TabApp = .browser, url: URL? = nil,
         command: String? = nil, workingDirectory: String? = nil,
         initialWorkingDirectory: String? = nil, autorun: Bool = false,
         sendSequence: [SendStep]? = nil,
         injectScripts: [URL] = [], args: [String: String] = [:]) {
        self.id = id
        self.app = app
        self.url = url
        self.command = command
        self.workingDirectory = workingDirectory
        self.initialWorkingDirectory = initialWorkingDirectory
        self.autorun = autorun
        self.sendSequence = sendSequence
        self.injectScripts = injectScripts
        self.args = args
    }

    init(from config: PaneConfig.SurfaceConfig) {
        self.id = UUID()
        self.app = config.kind ?? .browser
        self.url = config.url
        self.command = config.command
        self.workingDirectory = config.workingDirectory
        self.initialWorkingDirectory = config.initialWorkingDirectory
        self.autorun = config.autorun ?? false
        self.sendSequence = config.sendSequence
        self.injectScripts = config.injectScripts ?? []
        self.args = config.args ?? [:]
    }
}
