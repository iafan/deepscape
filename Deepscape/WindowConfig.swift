//
//  WindowConfig.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import Foundation

/// A single step in a terminal send sequence.
enum SendStep: Equatable, Codable {
    case text(String)
    case press(KeySpec)
    case keydown(KeySpec)
    case keyup(KeySpec)
    case pause(Int)

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try container.decodeIfPresent(String.self, forKey: .text) {
            self = .text(value)
        } else if let value = try container.decodeIfPresent(KeySpec.self, forKey: .press) {
            self = .press(value)
        } else if let value = try container.decodeIfPresent(KeySpec.self, forKey: .keydown) {
            self = .keydown(value)
        } else if let value = try container.decodeIfPresent(KeySpec.self, forKey: .keyup) {
            self = .keyup(value)
        } else if let value = try container.decodeIfPresent(Int.self, forKey: .pause) {
            self = .pause(value)
        } else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath,
                                      debugDescription: "Unknown SendStep type"))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let v): try container.encode(v, forKey: .text)
        case .press(let v): try container.encode(v, forKey: .press)
        case .keydown(let v): try container.encode(v, forKey: .keydown)
        case .keyup(let v): try container.encode(v, forKey: .keyup)
        case .pause(let v): try container.encode(v, forKey: .pause)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case text, press, keydown, keyup, pause
    }
}

enum TabApp: Hashable, Codable {
    case new
    case browser
    case terminal
    case plugin(String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "new": self = .new
        case "browser": self = .browser
        case "terminal", "libghostty": self = .terminal
        default: self = .plugin(raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .new: try container.encode("new")
        case .browser: try container.encode("browser")
        case .terminal: try container.encode("terminal")
        case .plugin(let name): try container.encode(name)
        }
    }
}

struct AppOverride: Codable {
    var url: String
}

enum ToolbarStyle: String, Codable, CaseIterable {
    case large, compact, tiny
}

extension ToolbarStyle {
    var tabBarStyle: TabBar.Style {
        switch self {
        case .large: .large
        case .compact: .compact
        case .tiny: .tiny
        }
    }
}

/// Which edge of a pane the tab menu sits on. `left`/`right` render vertically.
enum ToolbarPosition: String, Codable, CaseIterable {
    case top, bottom, left, right
    var isVertical: Bool { self == .left || self == .right }
}

enum DimensionValue: Codable, Equatable {
    case points(Double)
    case percent(Double)
    case fraction(Double, Double)

    func resolve(relativeTo screenDimension: Double) -> Double {
        switch self {
        case .points(let v):
            return v
        case .percent(let p):
            return screenDimension * p / 100.0
        case .fraction(let num, let den):
            return screenDimension * num / den
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Double.self) {
            self = .points(value)
            return
        }
        let str = try container.decode(String.self)
        if str.hasSuffix("%"), let value = Double(str.dropLast()) {
            self = .percent(value)
        } else if let slashIndex = str.firstIndex(of: "/"),
                  let num = Double(str[str.startIndex..<slashIndex]),
                  let den = Double(str[str.index(after: slashIndex)...]),
                  den != 0 {
            self = .fraction(num, den)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid dimension value: \(str). Expected a number, percentage (e.g. \"50%\"), or fraction (e.g. \"1/3\").")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .points(let v):
            try container.encode(v)
        case .percent(let p):
            try container.encode("\(p)%")
        case .fraction(let num, let den):
            try container.encode("\(num)/\(den)")
        }
    }
}

struct WindowConfig: Codable {
    struct TabConfig: Codable, Equatable {
        var title: String
        var app: TabApp?
        var url: URL?
        var command: String?
        var sendSequence: [SendStep]?
        var injectScripts: [URL]?
        var id: String?
        var args: [String: String]?
        var style: String?  // "light", "dark", or nil (inherit)
        /// The original URL string from JSON, before URL parsing. Used for macro expansion.
        var rawURLString: String?

        private enum CodingKeys: String, CodingKey {
            case title, app, url, command, sendSequence, injectScripts, id, args, style
        }

        init(title: String, app: TabApp? = nil, url: URL? = nil, command: String? = nil, sendSequence: [SendStep]? = nil, injectScripts: [URL]? = nil, id: String? = nil, args: [String: String]? = nil, style: String? = nil) {
            self.title = title
            self.app = app
            self.url = url
            self.command = command
            self.sendSequence = sendSequence
            self.injectScripts = injectScripts
            self.id = id
            self.args = args
            self.style = style
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decode(String.self, forKey: .title)
            app = try container.decodeIfPresent(TabApp.self, forKey: .app)
            id = try container.decodeIfPresent(String.self, forKey: .id)
            command = try container.decodeIfPresent(String.self, forKey: .command)
            sendSequence = try container.decodeIfPresent([SendStep].self, forKey: .sendSequence)
            args = try container.decodeIfPresent([String: String].self, forKey: .args)
            style = try container.decodeIfPresent(String.self, forKey: .style)
            if let urlString = try container.decodeIfPresent(String.self, forKey: .url) {
                rawURLString = urlString
                url = Self.parseURL(urlString)
            }
            if let scriptStrings = try container.decodeIfPresent([String].self, forKey: .injectScripts) {
                injectScripts = scriptStrings.map { Self.parseURL($0) }
            }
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
    }
    struct WindowFrame: Codable {
        var x: DimensionValue?
        var y: DimensionValue?
        var width: DimensionValue?
        var height: DimensionValue?
    }
    var tabs: [TabConfig]?
    /// Optional split layout. When present, the window content is a pane tree
    /// rooted at this split; otherwise it is a single tab group from `tabs`.
    var split: PaneConfig.SplitConfig?
    var window: WindowFrame?
    var alwaysOnTop: Bool?
    var focused: Bool?
    var focusable: Bool?
    var toolbarStyle: ToolbarStyle?
    var toolbarPosition: ToolbarPosition?
    var toolbarWidth: Double?
    var toolbarHidden: Bool?
    var trafficLightsHidden: Bool?
    var apps: [String: AppOverride]?

    private enum CodingKeys: String, CodingKey {
        case tabs, split, window, alwaysOnTop, focused, focusable, toolbarStyle, toolbarPosition, toolbarWidth, toolbarHidden, trafficLightsHidden, apps
        case compactToolbar // backward compat
    }

    init(
        tabs: [TabConfig]? = nil,
        split: PaneConfig.SplitConfig? = nil,
        window: WindowFrame? = nil,
        alwaysOnTop: Bool? = nil,
        focused: Bool? = nil,
        focusable: Bool? = nil,
        toolbarStyle: ToolbarStyle? = nil,
        toolbarPosition: ToolbarPosition? = nil,
        toolbarWidth: Double? = nil,
        toolbarHidden: Bool? = nil,
        trafficLightsHidden: Bool? = nil,
        apps: [String: AppOverride]? = nil
    ) {
        self.tabs = tabs
        self.split = split
        self.window = window
        self.alwaysOnTop = alwaysOnTop
        self.focused = focused
        self.focusable = focusable
        self.toolbarStyle = toolbarStyle
        self.toolbarPosition = toolbarPosition
        self.toolbarWidth = toolbarWidth
        self.toolbarHidden = toolbarHidden
        self.trafficLightsHidden = trafficLightsHidden
        self.apps = apps
    }

    /// The window content as a pane tree. A top-level `split` becomes the root;
    /// otherwise the legacy `tabs` array is wrapped in a single root tab group.
    var rootPane: PaneConfig {
        if let split {
            return .split(split)
        }
        return .tabGroup(PaneConfig.TabGroupConfig(tabs: tabs ?? []))
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tabs = try container.decodeIfPresent([TabConfig].self, forKey: .tabs)
        split = try container.decodeIfPresent(PaneConfig.SplitConfig.self, forKey: .split)
        window = try container.decodeIfPresent(WindowFrame.self, forKey: .window)
        alwaysOnTop = try container.decodeIfPresent(Bool.self, forKey: .alwaysOnTop)
        focused = try container.decodeIfPresent(Bool.self, forKey: .focused)
        focusable = try container.decodeIfPresent(Bool.self, forKey: .focusable)
        toolbarPosition = try container.decodeIfPresent(ToolbarPosition.self, forKey: .toolbarPosition)
        toolbarWidth = try container.decodeIfPresent(Double.self, forKey: .toolbarWidth)
        toolbarHidden = try container.decodeIfPresent(Bool.self, forKey: .toolbarHidden)
        trafficLightsHidden = try container.decodeIfPresent(Bool.self, forKey: .trafficLightsHidden)
        apps = try container.decodeIfPresent([String: AppOverride].self, forKey: .apps)
        // Prefer toolbarStyle; fall back to legacy compactToolbar bool
        if let style = try container.decodeIfPresent(ToolbarStyle.self, forKey: .toolbarStyle) {
            toolbarStyle = style
        } else if let compact = try container.decodeIfPresent(Bool.self, forKey: .compactToolbar) {
            toolbarStyle = compact ? .compact : .large
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(tabs, forKey: .tabs)
        try container.encodeIfPresent(split, forKey: .split)
        try container.encodeIfPresent(window, forKey: .window)
        try container.encodeIfPresent(alwaysOnTop, forKey: .alwaysOnTop)
        try container.encodeIfPresent(focused, forKey: .focused)
        try container.encodeIfPresent(focusable, forKey: .focusable)
        try container.encodeIfPresent(toolbarStyle, forKey: .toolbarStyle)
        try container.encodeIfPresent(toolbarPosition, forKey: .toolbarPosition)
        try container.encodeIfPresent(toolbarWidth, forKey: .toolbarWidth)
        try container.encodeIfPresent(toolbarHidden, forKey: .toolbarHidden)
        try container.encodeIfPresent(trafficLightsHidden, forKey: .trafficLightsHidden)
        try container.encodeIfPresent(apps, forKey: .apps)
    }

    /// Resolves a URL that may be relative to the config directory.
    private static func resolveURL(_ url: URL, configDir: String) -> URL {
        guard url.scheme == nil else { return url }
        let rawPath = url.relativeString.removingPercentEncoding
            ?? url.relativeString
        let absolutePath: String
        if rawPath.hasPrefix("/") {
            absolutePath = rawPath
        } else {
            absolutePath = ((configDir as NSString)
                .appendingPathComponent(rawPath) as NSString)
                .standardizingPath
        }
        return URL(fileURLWithPath: absolutePath)
    }

    /// Expands {{DS_FOLDER_ID}} and {{DS_PORT_BASE}} macros, resolves relative tab URLs,
    /// script paths, and args values against the config file's directory.
    mutating func resolveTabURLs(
        configPath: String,
        resolvePathsForApp: (_ appName: String, _ projectDir: String?) -> [String] = { _, _ in [] }
    ) {
        let configDir = (configPath as NSString).deletingLastPathComponent
        let projectDir = (configDir as NSString).deletingLastPathComponent
        let resolve: (TabConfig) -> TabConfig = { tab in
            Self.resolveTabConfig(tab, configDir: configDir, projectDir: projectDir,
                                   resolvePathsForApp: resolvePathsForApp)
        }
        if let tabs {
            self.tabs = tabs.map(resolve)
        }
        if let split {
            if case .split(let resolvedSplit) = PaneConfig.split(split).mappingTabs(resolve) {
                self.split = resolvedSplit
            }
        }
    }

    /// Expands macros and resolves relative URLs, script paths, and path-typed args
    /// for a single tab config, relative to the config file's directory.
    private static func resolveTabConfig(
        _ tab: TabConfig,
        configDir: String,
        projectDir: String,
        resolvePathsForApp: (_ appName: String, _ projectDir: String?) -> [String]
    ) -> TabConfig {
        var resolved = tab
        if let raw = tab.rawURLString {
            // Expand macros on the raw string BEFORE URL parsing to avoid double-encoding
            let expanded = MacroExpander.expandMacros(in: raw, folderPath: projectDir)
            resolved.url = TabConfig.parseURL(expanded)
            resolved.rawURLString = nil
        }
        if let url = resolved.url {
            resolved.url = Self.resolveURL(url, configDir: configDir)
        }
        if let scripts = tab.injectScripts {
            resolved.injectScripts = scripts.map { Self.resolveURL($0, configDir: configDir) }
        }
        // Resolve args: expand macros and resolve declared path args
        if let args = resolved.args {
            let pathKeys: Set<String>
            if case .plugin(let name) = tab.app {
                pathKeys = Set(resolvePathsForApp(name, projectDir))
            } else {
                pathKeys = []
            }
            var resolvedArgs: [String: String] = [:]
            for (key, value) in args {
                var v = MacroExpander.expandMacros(in: value, folderPath: projectDir)
                if pathKeys.contains(key) && !v.hasPrefix("/") {
                    v = ((configDir as NSString)
                        .appendingPathComponent(v) as NSString)
                        .standardizingPath
                }
                resolvedArgs[key] = v
            }
            resolved.args = resolvedArgs
        }
        return resolved
    }
}