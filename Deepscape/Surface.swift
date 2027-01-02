//
//  Surface.swift
//  Deepscape
//
//  The leaf of the pane tree: a description of a single app view (browser,
//  terminal, plugin, or the blank tab type selector). A `Tab` whose `pane` is `.surface`
//  renders one of these; the live NSView backing it is owned by `TabViewStore`,
//  keyed by the owning tab's id.
//
//  A surface is exactly one kind at a time, so the kind-specific fields live in
//  per-kind payloads on the `content` enum (rather than a flat bag of optionals
//  where a browser could carry a `currentDir`). Shared metadata — the
//  identity and macro `args` every kind needs — stays on the surface itself. Read
//  or mutate kind-specific state through the typed `browser` / `terminal`
//  accessors, which are nil for the wrong kind.
//

import Foundation

/// What a leaf pane shows. Value type — the live view it maps to lives in the store.
struct Surface: Equatable, Identifiable {
    /// Stable identity for this surface node. Distinct from the owning tab's id
    /// (the store keys tab-owned surfaces by the tab id); used so a surface can be
    /// a pane-tree node in its own right.
    let id: UUID
    /// Runtime args passed to a plugin (and expanded macros); shared metadata, so it
    /// lives outside the kind payload. Empty for surfaces that take no args.
    var args: [String: String]
    /// The profile this surface belongs to — its own property, not the window's, so it
    /// survives a move to another window (a private tab stays private, and keeps its badge,
    /// wherever it's dragged). A new tab inherits its window's default profile at birth (the
    /// window's profile only decides what *new* tabs get). Only browser surfaces use the
    /// derived data store today; on other kinds it's inert metadata for now. See [[ProfileKind]].
    var profileKind: ProfileKind = .default
    /// This pane's scope as an opener of named targets: the pages it shows reach the panes
    /// named in this scope (see `NamedTarget`). Assigned on its first named-target open.
    var targetScope: String?
    /// This pane's name as a link target, when an opener created it. Surface-level
    /// rather than per kind, so it survives the pane switching between browser and app.
    var target: NamedTarget?
    /// The content's zoom factor (1 = actual size): a web page's page zoom, or a terminal's font
    /// size as a multiple of the configured one. Surface-level because browser, app and
    /// terminal surfaces all zoom; inert on the kinds that don't. See `ZoomStep`.
    var zoom: Double = 1
    /// Runtime-only: its command or page came from a synced file and hasn't been approved on this Mac
    /// (`SyncedLayout`), so it waits behind its card whatever `autorun` or `autoOpen` say.
    var needsApproval = false
    /// The kind-specific state. The one place a surface's kind is decided.
    var content: Content

    /// A surface's kind and its own fields, together — so only the fields that make
    /// sense for a kind exist on it.
    enum Content: Equatable {
        /// The blank tab type selector: nothing loaded yet.
        case new
        case browser(Browser)
        case terminal(Terminal)
        case plugin(name: String)
        /// A stub standing in for content detached into its own window.
        case detachedPlaceholder
    }

    /// A browser surface's state.
    struct Browser: Equatable {
        /// The URL a browser tab loads — the seed set explicitly by the user (config, or the
        /// Edit dialog). Never overwritten by live navigation. When set it always wins: the
        /// tab reopens at this URL and the live `currentUrl` is not even persisted. Analogous
        /// to a terminal's `initialDir`.
        var initialUrl: URL?
        /// A browser tab's live location, snapshotted on save so a restored tab reopens where
        /// it was left (redirects and link clicks included). Used only when `initialUrl` is
        /// unset. Analogous to a terminal's `currentDir`; nil for a fresh tab.
        var currentUrl: URL?
        /// Whether the web view loads immediately. When false (the default), the tab shows a
        /// "click to open" card with the URL and only loads it on click/Enter — the browser
        /// analogue of a terminal's `autorun`. No effect without a URL (`url == nil` shows the
        /// address chooser regardless).
        var autoOpen: Bool = false
        var injectScripts: [URL] = []
        /// Runtime-only: the tab counts as opened even when `autoOpen` is off — set when it's
        /// opened from its card, when auto-open is turned off while its page is live, and on a
        /// copy of a loaded tab (so duplicating it yields a loaded copy). Never serialized (a
        /// save keeps the user's real `autoOpen`), so it lasts only the session. See
        /// `Tab.awaitsOpen`.
        var startOpened: Bool = false

        /// The URL a browser surface actually loads: the user's seed when set (it always
        /// wins), else its restored live location. nil means the tab has no URL yet (shows
        /// the address field).
        var url: URL? { initialUrl ?? currentUrl }
    }

    /// A terminal surface's state.
    struct Terminal: Equatable {
        var command: String?
        /// Terminal current directory (absolute). Tracked live and persisted so a restored
        /// terminal reopens where it was left; nil falls back to the project directory /
        /// shell default. Used only when `initialDir` is unset.
        var currentDir: String?
        /// Terminal initial directory (absolute), set explicitly by the user. When set it
        /// always wins: the command always runs in this directory and the live
        /// `currentDir` is not even persisted. nil falls back to the project directory.
        var initialDir: String?
        /// When a `command` is set, whether it runs immediately. False shows a "click to run"
        /// card instead. No effect without a `command`.
        var autorun: Bool = false
        var sendSequence: [SendStep]?
    }

    /// Replace waiting for approval with the surface's own settings for waiting (see
    /// `Tab.disarmUnapproved`).
    mutating func disarmIfUnapproved() {
        guard needsApproval else { return }
        needsApproval = false
        switch content {
        case .browser(var browser):
            // Only a pinned page can wait to be opened.
            browser.initialUrl = browser.url
            browser.currentUrl = nil
            browser.autoOpen = false
            content = .browser(browser)
        case .terminal(var terminal):
            terminal.autorun = false
            terminal.sendSequence = nil
            content = .terminal(terminal)
        case .new, .plugin, .detachedPlaceholder:
            break
        }
    }

    init(id: UUID = UUID(), content: Content, args: [String: String] = [:],
         profileKind: ProfileKind = .default) {
        self.id = id
        self.content = content
        self.args = args
        self.profileKind = profileKind
    }

    init(from config: PaneConfig.SurfaceConfig) {
        self.id = UUID()
        self.args = config.args ?? [:]
        self.targetScope = config.targetScope
        self.target = config.target
        self.zoom = config.zoom ?? 1
        self.needsApproval = config.needsApproval
        switch config.content {
        case .new:
            self.content = .new
        case .detachedPlaceholder:
            self.content = .detachedPlaceholder
        case .plugin(let name):
            self.content = .plugin(name: name)
        case .browser(let b):
            self.content = .browser(Browser(
                initialUrl: b.initialUrl,
                currentUrl: b.currentUrl,
                autoOpen: b.autoOpen ?? false,
                injectScripts: b.injectScripts ?? []
            ))
        case .terminal(let t):
            self.content = .terminal(Terminal(
                command: t.command,
                currentDir: t.currentDir,
                initialDir: t.initialDir,
                autorun: t.autorun ?? false,
                sendSequence: t.sendSequence
            ))
        }
    }
}

extension Surface {
    /// Which app fills the surface — the discriminator derived from `content`. Setting it
    /// to a different kind resets the surface to that kind's empty state (used by the
    /// tab type selector's buttons that turn a `new` surface into a browser or terminal).
    var app: TabApp {
        get {
            switch content {
            case .new: return .new
            case .browser: return .browser
            case .terminal: return .terminal
            case .plugin(let name): return .plugin(name)
            case .detachedPlaceholder: return .detachedPlaceholder
            }
        }
        set {
            guard newValue != app else { return }
            switch newValue {
            case .new: content = .new
            case .browser: content = .browser(Browser())
            case .terminal: content = .terminal(Terminal())
            case .plugin(let name): content = .plugin(name: name)
            case .detachedPlaceholder: content = .detachedPlaceholder
            }
        }
    }

    /// The browser state when this is a browser surface; nil otherwise. Assigning through
    /// it (e.g. `surface.browser?.currentUrl = url`) mutates a browser surface in place and
    /// is a no-op on any other kind.
    var browser: Browser? {
        get { if case .browser(let b) = content { return b }; return nil }
        set { if let newValue { content = .browser(newValue) } }
    }

    /// The terminal state when this is a terminal surface; nil otherwise. See `browser`.
    var terminal: Terminal? {
        get { if case .terminal(let t) = content { return t }; return nil }
        set { if let newValue { content = .terminal(newValue) } }
    }

    /// The URL a browser surface actually loads; nil for a non-browser or URL-less surface.
    var browserURL: URL? { browser?.url }
}
