//
//  Pane.swift
//  Deepscape
//
//  Recursive layout model for split views. A window's content is a tree of
//  panes: a `split` divides space between child panes, while a `tabGroup` is a
//  self-contained "mini-window" with its own tab bar and set of tabs.
//

import Foundation

/// How a split arranges its child panes.
///
/// `horizontal` places panes side by side (left→right); ratios divide the width.
/// `vertical` stacks panes (top→bottom); ratios divide the height.
enum PaneOrientation: String, Codable, CaseIterable {
    case horizontal
    case vertical
}

/// Parsed layout node, decoded from a window config. The tree is uniform: every
/// node declares its `type` and (for containers) its `children`, mirroring the
/// runtime `PaneNode`. A node is exactly one of:
/// - `{ "type": "surface", "title": …, "kind": "browser"|"terminal"|"new"|<plugin>, "url": …, … }`
/// - `{ "type": "split", "orientation": …, "ratios": [Double]?, "children": [PaneConfig] }`
/// - `{ "type": "group", "selected": Int?, "toolbar…"?, "children": [PaneConfig] }`
///
/// A `split`'s children are laid out as tiled panes; a `group`'s children are its
/// tabs (each child's `title` is its tab label). A surface is the leaf view.
indirect enum PaneConfig: Codable, Equatable {
    case surface(SurfaceConfig)
    case split(SplitConfig)
    case group(GroupConfig)

    /// A leaf view (browser, terminal, plugin, or the blank tab type selector).
    ///
    /// A surface is exactly one kind, so the kind-specific fields live in per-kind payloads
    /// on `content` — mirroring the runtime `Surface`. The JSON stays flat (every field sits
    /// beside `type`/`kind`, unchanged on disk); the hand-written `Codable` below flattens the
    /// payload, dispatching on `kind` so each kind decodes only its own fields. Read or mutate
    /// kind-specific state through the typed `browser` / `terminal` accessors.
    struct SurfaceConfig: Codable, Equatable {
        /// Tab label when this surface is a group child.
        var title: String?
        /// Whether `title` is auto-managed (see `Tab.autoTitle`). Written only when true;
        /// a missing flag on a config that has an explicit title means the title is
        /// user-chosen (sticky). A browser tab auto-relabels itself from its page title
        /// only while this is true.
        var autoTitle: Bool?
        var id: String?
        var args: [String: String]?
        var style: String?  // "light", "dark", or nil (inherit)
        /// Shared token linking a detached tab to its placeholder (see `Tab.detachLinkID`).
        /// Tab-level metadata: for a leaf tab it lives on this surface config.
        var detachLinkID: String?
        /// The tab's claims (see `PaneConfig+Claims`).
        var portBase: Int?
        var ownPorts: Bool?
        var syncFile: String?
        /// The pane's scope as an opener of named targets (see `Surface.targetScope`).
        var targetScope: String?
        /// The pane's name as a link target (see `Surface.target`).
        var target: NamedTarget?
        /// The content's zoom factor (see `Surface.zoom`). Written only when not 1.
        var zoom: Double?
        /// Runtime-only, never in a file (see `Surface.needsApproval`).
        var needsApproval = false
        /// The kind-specific state. The one place a config's kind is decided.
        var content: Content

        /// A config's kind and its own fields, together. Mirrors `Surface.Content`.
        enum Content: Equatable {
            case new
            case browser(Browser)
            case terminal(Terminal)
            case plugin(name: String)
            case detachedPlaceholder
        }

        /// A browser config's fields.
        struct Browser: Equatable {
            /// The URL a browser tab loads — the seed set explicitly by the user. Live
            /// navigation (redirects, link clicks) never changes this. When set it always
            /// wins and `currentUrl` is omitted on save. Analogous to `initialDir` for terminals.
            var initialUrl: URL?
            /// A browser tab's live location, written automatically on save so a restored tab
            /// reopens where it was left. Used only when `initialUrl` is unset (and omitted on
            /// save when it is set). Machine-managed (not authored by hand); analogous to
            /// `currentDir` for terminals.
            var currentUrl: URL?
            /// Whether the web view loads immediately. Defaults to false (omitted): the tab
            /// shows a "click to open" card that loads the URL only on click. The browser
            /// analogue of `autorun`; ignored when the tab has no URL.
            var autoOpen: Bool?
            var injectScripts: [URL]?
            /// The original URL string from JSON, before URL parsing. Used for macro expansion.
            var rawURLString: String?
            /// `currentUrl` as text while it has a port macro, which no `URL` can hold.
            var rawCurrentURLString: String?
        }

        /// A terminal config's fields.
        struct Terminal: Equatable {
            var command: String?
            /// Terminal current directory, resolved like `initialDir`. Written automatically on
            /// save, capturing the shell's live directory; restores a session where it was left.
            /// Used only when `initialDir` is unset (and omitted on save when it is set).
            var currentDir: String?
            /// Terminal initial directory, set explicitly by the user; may be relative to the
            /// config file's folder (see `WindowConfig.resolveForConfigFile`). When set it always
            /// wins: the session starts here and `currentDir` is omitted on save.
            var initialDir: String?
            /// When a `command` is set, whether it runs immediately on surface creation.
            /// Defaults to false (omitted): the terminal shows a "click to run" card and
            /// only starts the command when the user clicks. Ignored without a `command`.
            var autorun: Bool?
            var sendSequence: [SendStep]?
        }

        private enum CodingKeys: String, CodingKey {
            case title, autoTitle, kind, initialUrl, currentUrl, command, currentDir,
                 initialDir, autorun, autoOpen, sendSequence, injectScripts, id, args, style,
                 detachLinkID, portBase, ownPorts, syncFile, targetScope, target, zoom
        }

        init(title: String? = nil, autoTitle: Bool? = nil, id: String? = nil,
             args: [String: String]? = nil, style: String? = nil, detachLinkID: String? = nil,
             targetScope: String? = nil, target: NamedTarget? = nil, zoom: Double? = nil,
             needsApproval: Bool = false, content: Content) {
            self.title = title
            self.autoTitle = autoTitle
            self.id = id
            self.args = args
            self.style = style
            self.detachLinkID = detachLinkID
            self.targetScope = targetScope
            self.target = target
            self.zoom = zoom
            self.needsApproval = needsApproval
            self.content = content
        }

        /// A surface the app builds itself (a new window's starting tab), labeled `title` or,
        /// with none, its kind's default name. The label is only a placeholder, so it's flagged
        /// auto-managed: an explicit title without the flag reads as user-chosen (sticky), and
        /// the tab would never re-label from the app picked in it or the page it loads.
        static func placeholder(_ content: Content, title: String? = nil) -> SurfaceConfig {
            SurfaceConfig(title: title, autoTitle: true, content: content)
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decodeIfPresent(String.self, forKey: .title)
            autoTitle = try container.decodeIfPresent(Bool.self, forKey: .autoTitle)
            id = try container.decodeIfPresent(String.self, forKey: .id)
            args = try container.decodeArgsIfPresent(forKey: .args)
            style = try container.decodeIfPresent(String.self, forKey: .style)
            detachLinkID = try container.decodeIfPresent(String.self, forKey: .detachLinkID)
            portBase = try container.decodeIfPresent(Int.self, forKey: .portBase)
            ownPorts = try container.decodeIfPresent(Bool.self, forKey: .ownPorts)
            syncFile = try container.decodeIfPresent(String.self, forKey: .syncFile)
            targetScope = try container.decodeIfPresent(String.self, forKey: .targetScope)
            target = try container.decodeIfPresent(NamedTarget.self, forKey: .target)
            zoom = try container.decodeIfPresent(Double.self, forKey: .zoom)

            // Dispatch on `kind` (defaulting to browser when omitted); each kind reads only
            // its own fields, so the field list can't drift between kinds.
            let kind = try container.decodeIfPresent(TabApp.self, forKey: .kind) ?? .browser
            switch kind {
            case .new:
                content = .new
            case .detachedPlaceholder:
                content = .detachedPlaceholder
            case .plugin(let name):
                content = .plugin(name: name)
            case .terminal:
                content = .terminal(Terminal(
                    command: try container.decodeIfPresent(String.self, forKey: .command),
                    currentDir: try container.decodeIfPresent(String.self, forKey: .currentDir),
                    initialDir: try container.decodeIfPresent(String.self, forKey: .initialDir),
                    autorun: try container.decodeIfPresent(Bool.self, forKey: .autorun),
                    sendSequence: try container.decodeIfPresent([SendStep].self, forKey: .sendSequence)
                ))
            case .browser:
                var browser = Browser(
                    autoOpen: try container.decodeIfPresent(Bool.self, forKey: .autoOpen)
                )
                if let urlString = try container.decodeIfPresent(String.self, forKey: .initialUrl) {
                    browser.rawURLString = urlString
                    if !PortMacros.hasMacro(urlString) {
                        browser.initialUrl = Self.parseURL(urlString).canonicalizedForBrowser
                    }
                }
                if let currentUrlString = try container.decodeIfPresent(String.self, forKey: .currentUrl) {
                    if PortMacros.hasMacro(currentUrlString) {
                        browser.rawCurrentURLString = currentUrlString
                    } else {
                        browser.currentUrl = Self.parseURL(currentUrlString)
                    }
                }
                if let scriptStrings = try container.decodeIfPresent([String].self, forKey: .injectScripts) {
                    browser.injectScripts = scriptStrings.map { Self.parseURL($0) }
                }
                content = .browser(browser)
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(title, forKey: .title)
            try container.encodeIfPresent(autoTitle, forKey: .autoTitle)
            try container.encode(kind, forKey: .kind)
            switch content {
            case .new, .detachedPlaceholder, .plugin:
                break
            case .browser(let b):
                try container.encodeIfPresent(b.rawURLString ?? b.initialUrl?.absoluteString, forKey: .initialUrl)
                try container.encodeIfPresent(b.rawCurrentURLString ?? b.currentUrl?.absoluteString, forKey: .currentUrl)
                try container.encodeIfPresent(b.autoOpen, forKey: .autoOpen)
                try container.encodeIfPresent(b.injectScripts?.map(\.absoluteString), forKey: .injectScripts)
            case .terminal(let t):
                try container.encodeIfPresent(t.command, forKey: .command)
                try container.encodeIfPresent(t.currentDir, forKey: .currentDir)
                try container.encodeIfPresent(t.initialDir, forKey: .initialDir)
                try container.encodeIfPresent(t.autorun, forKey: .autorun)
                try container.encodeIfPresent(t.sendSequence, forKey: .sendSequence)
            }
            try container.encodeIfPresent(id, forKey: .id)
            try container.encodeIfPresent(args, forKey: .args)
            try container.encodeIfPresent(style, forKey: .style)
            try container.encodeIfPresent(detachLinkID, forKey: .detachLinkID)
            try container.encodeIfPresent(portBase, forKey: .portBase)
            try container.encodeIfPresent(ownPorts, forKey: .ownPorts)
            try container.encodeIfPresent(syncFile, forKey: .syncFile)
            try container.encodeIfPresent(targetScope, forKey: .targetScope)
            try container.encodeIfPresent(target, forKey: .target)
            try container.encodeIfPresent(zoom, forKey: .zoom)
        }

        static func parseURL(_ string: String) -> URL {
            if let parsed = URL(string: string) {
                return parsed
            } else if let encoded = string.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                      let parsed = URL(string: encoded) {
                return parsed
            }
            return URL(string: string)!
        }

        /// Which app fills the surface — the discriminator derived from `content`.
        var kind: TabApp {
            switch content {
            case .new: return .new
            case .browser: return .browser
            case .terminal: return .terminal
            case .plugin(let name): return .plugin(name)
            case .detachedPlaceholder: return .detachedPlaceholder
            }
        }

        /// The browser fields when this is a browser config; nil otherwise. Assigning
        /// through it mutates a browser config in place and is a no-op on any other kind.
        var browser: Browser? {
            get { if case .browser(let b) = content { return b }; return nil }
            set { if let newValue { content = .browser(newValue) } }
        }

        /// The terminal fields when this is a terminal config; nil otherwise. See `browser`.
        var terminal: Terminal? {
            get { if case .terminal(let t) = content { return t }; return nil }
            set { if let newValue { content = .terminal(newValue) } }
        }
    }

    /// A split container dividing space between `children`.
    struct SplitConfig: Codable, Equatable {
        var title: String?
        /// Whether `title` is auto-managed (see `Tab.autoTitle`); used when this split is a
        /// tab's content. Written only when true.
        var autoTitle: Bool?
        var id: String?
        var orientation: PaneOrientation
        /// Initial size fractions per child. Optional — equal split when omitted or
        /// mismatched in count. Live divider drags override these in memory only.
        var ratios: [Double]?
        var children: [PaneConfig]
        /// Per-tab theme override when this split is a tab's content ("light"/"dark"/nil).
        var style: String?
        /// Detach-link token when this split is a detached tab's content (see `Tab.detachLinkID`).
        var detachLinkID: String?
        /// The tab's claims (see `PaneConfig+Claims`).
        var portBase: Int?
        var ownPorts: Bool?
        var syncFile: String?

        private enum CodingKeys: String, CodingKey {
            case title, autoTitle, id, orientation, ratios, children, style, detachLinkID, portBase,
                 ownPorts, syncFile
        }
    }

    /// A tab group: `children` are its tabs (each child's `title` is the tab label).
    struct GroupConfig: Codable, Equatable {
        var title: String?
        /// Whether `title` is auto-managed (see `Tab.autoTitle`); used when this group is a
        /// tab's content. Written only when true.
        var autoTitle: Bool?
        var id: String?
        /// Per-tab theme override when this group is a tab's content ("light"/"dark"/nil).
        var style: String?
        /// Index of the initially selected tab. Defaults to 0.
        var selected: Int?
        /// Marks this group as the window's active (focused) pane. At most one group in a
        /// window carries it; on restore it drives which pane gets keyboard focus and the
        /// tab highlight. Omitted (nil) for non-active groups.
        var active: Bool?
        /// Per-pane chrome overrides. When nil, inherit the window-level default.
        var toolbarHidden: Bool?
        var toolbarStyle: ToolbarStyle?
        var toolbarPosition: ToolbarPosition?
        var toolbarWidth: Double?
        var children: [PaneConfig]
        /// Detach-link token when this group is a detached tab's content (see `Tab.detachLinkID`).
        var detachLinkID: String?
        /// The tab's claims (see `PaneConfig+Claims`).
        var portBase: Int?
        var ownPorts: Bool?
        var syncFile: String?

        private enum CodingKeys: String, CodingKey {
            case title, autoTitle, id, selected, active, toolbarHidden, toolbarStyle, toolbarPosition, toolbarWidth, children, style, detachLinkID,
                 portBase, ownPorts, syncFile
        }
    }

    private enum TypeKey: String, CodingKey { case type }
    enum NodeType: String, Codable, CaseIterable { case surface, split, group }

    init(from decoder: Decoder) throws {
        let typeContainer = try decoder.container(keyedBy: TypeKey.self)
        let type = try typeContainer.decode(NodeType.self, forKey: .type)
        switch type {
        case .surface: self = .surface(try SurfaceConfig(from: decoder))
        case .split:   self = .split(try SplitConfig(from: decoder))
        case .group:   self = .group(try GroupConfig(from: decoder))
        }
    }

    func encode(to encoder: Encoder) throws {
        // Write the discriminator, then the node's own fields into the same container.
        var typeContainer = encoder.container(keyedBy: TypeKey.self)
        switch self {
        case .surface(let cfg):
            try typeContainer.encode(NodeType.surface, forKey: .type)
            try cfg.encode(to: encoder)
        case .split(let cfg):
            try typeContainer.encode(NodeType.split, forKey: .type)
            try cfg.encode(to: encoder)
        case .group(let cfg):
            try typeContainer.encode(NodeType.group, forKey: .type)
            try cfg.encode(to: encoder)
        }
    }
}

/// The metadata every pane node carries *as a tab*: its label, whether that label is
/// auto-managed, its stable id, and its per-tab theme override. All three config kinds
/// declare these fields (with flat JSON), so conforming them lets `PaneConfig` read the
/// metadata through a single bridge instead of a per-field switch.
protocol TabNodeConfig {
    var title: String? { get }
    var autoTitle: Bool? { get }
    var id: String? { get }
    var style: String? { get }
    var detachLinkID: String? { get }
    var portBase: Int? { get }
    var ownPorts: Bool? { get }
    var syncFile: String? { get }
}

extension TabNodeConfig {
    var claims: TabClaims { TabClaims(portBase: portBase, syncFile: syncFile) }
}

extension PaneConfig.SurfaceConfig: TabNodeConfig {}
extension PaneConfig.SplitConfig: TabNodeConfig {}
extension PaneConfig.GroupConfig: TabNodeConfig {}

extension PaneConfig {
    /// The shared tab metadata for whichever kind this is — the one place that maps the
    /// enum to its payload. The metadata accessors below read through it, so adding a
    /// shared field means adding one line here, not a new three-case switch.
    var tabNode: any TabNodeConfig {
        switch self {
        case .surface(let cfg): return cfg
        case .split(let cfg): return cfg
        case .group(let cfg): return cfg
        }
    }

    /// The node's tab label (used when it is a group child).
    var title: String? { tabNode.title }

    /// Whether the node's tab label is auto-managed (used when it is a group child).
    var autoTitle: Bool? { tabNode.autoTitle }

    /// The node's per-tab theme override (used when it is a group child).
    var style: String? { tabNode.style }

    /// The node's detach-link token (used when it is a detached tab's content).
    var detachLinkID: String? { tabNode.detachLinkID }

    /// An explicit stable id, when the config provides one.
    var nodeID: String? { tabNode.id }

    /// A group's or split's children; empty for a surface leaf.
    var children: [PaneConfig] {
        switch self {
        case .surface: return []
        case .split(let cfg): return cfg.children
        case .group(let cfg): return cfg.children
        }
    }

    /// A content signature used to disambiguate reconciliation keys.
    var contentSignature: String {
        switch self {
        case .surface(let cfg):
            switch cfg.content {
            case .browser(let b): return b.initialUrl?.absoluteString ?? b.currentUrl?.absoluteString ?? ""
            case .terminal(let t): return t.command ?? ""
            case .new, .plugin, .detachedPlaceholder: return ""
            }
        case .split(let cfg): return "split:\(cfg.orientation.rawValue):\(cfg.children.count)"
        case .group(let cfg): return "group:\(cfg.children.count)"
        }
    }

    /// Every surface (leaf) config in this tree, depth-first. Used for URL/path
    /// resolution and surface-lifecycle bookkeeping.
    var allSurfaces: [SurfaceConfig] {
        switch self {
        case .surface(let cfg): return [cfg]
        case .split(let cfg): return cfg.children.flatMap { $0.allSurfaces }
        case .group(let cfg): return cfg.children.flatMap { $0.allSurfaces }
        }
    }

    /// Returns a copy of this tree with `transform` applied to every surface config.
    func mappingSurfaces(_ transform: (SurfaceConfig) -> SurfaceConfig) -> PaneConfig {
        switch self {
        case .surface(let cfg):
            return .surface(transform(cfg))
        case .split(var cfg):
            cfg.children = cfg.children.map { $0.mappingSurfaces(transform) }
            return .split(cfg)
        case .group(var cfg):
            cfg.children = cfg.children.map { $0.mappingSurfaces(transform) }
            return .group(cfg)
        }
    }
}
