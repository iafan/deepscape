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
    /// A stub leaf shown in place of a tab whose content has been detached into its own
    /// window (leader+Enter "focus a tab"). It creates no live view; its `Tab.detachLinkID`
    /// links it to the detached content. See `WindowController.focusDetachActiveTab`.
    case detachedPlaceholder

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "new": self = .new
        case "browser": self = .browser
        case "terminal", "libghostty": self = .terminal
        case "detached-placeholder": self = .detachedPlaceholder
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
        case .detachedPlaceholder: try container.encode("detached-placeholder")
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

    /// Which side a tab's tooltip should appear on: the side facing *away* from the strip,
    /// into the content — below a top strip, above a bottom strip, right of a left sidebar,
    /// left of a right sidebar.
    var tooltipPlacement: TooltipPlacement {
        switch self {
        case .top: return .bottom
        case .bottom: return .top
        case .left: return .right
        case .right: return .left
        }
    }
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
    struct WindowFrame: Codable {
        var x: DimensionValue?
        var y: DimensionValue?
        var width: DimensionValue?
        var height: DimensionValue?
    }
    /// The window's content: a uniform node tree (surface / split / group). Toolbar
    /// chrome lives on the group nodes, not the window. Absent means an empty group.
    var scene: PaneConfig?
    var window: WindowFrame?
    var alwaysOnTop: Bool?
    var focused: Bool?
    var focusable: Bool?
    var trafficLightsHidden: Bool?
    /// The fill drawn behind top-level toolbars (solid, gradient, or image). Absent by default.
    var personalization: Personalization?
    /// Window-level style override (`"light"`/`"dark"`) forced onto the whole pane tree,
    /// sitting above tabs in the inheritance chain. Absent (or `"inherit"`) defers to the
    /// global style and each content type's own default.
    var style: String?
    var apps: [String: AppOverride]?

    private enum CodingKeys: String, CodingKey {
        case scene, window, alwaysOnTop, focused, focusable, trafficLightsHidden
        case personalize
        /// Legacy key (pre-"Personalize"); decoded as a gradient personalization.
        case accentColors
        case style
        case apps
    }

    init(
        scene: PaneConfig? = nil,
        window: WindowFrame? = nil,
        alwaysOnTop: Bool? = nil,
        focused: Bool? = nil,
        focusable: Bool? = nil,
        trafficLightsHidden: Bool? = nil,
        personalization: Personalization? = nil,
        style: String? = nil,
        apps: [String: AppOverride]? = nil
    ) {
        self.scene = scene
        self.window = window
        self.alwaysOnTop = alwaysOnTop
        self.focused = focused
        self.focusable = focusable
        self.trafficLightsHidden = trafficLightsHidden
        self.personalization = personalization
        self.style = style
        self.apps = apps
    }

    /// The window content as a node tree. Defaults to an empty group when the
    /// config omits `scene`.
    var sceneNode: PaneConfig {
        scene ?? .group(PaneConfig.GroupConfig(children: []))
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scene = try container.decodeIfPresent(PaneConfig.self, forKey: .scene)
        window = try container.decodeIfPresent(WindowFrame.self, forKey: .window)
        alwaysOnTop = try container.decodeIfPresent(Bool.self, forKey: .alwaysOnTop)
        focused = try container.decodeIfPresent(Bool.self, forKey: .focused)
        focusable = try container.decodeIfPresent(Bool.self, forKey: .focusable)
        trafficLightsHidden = try container.decodeIfPresent(Bool.self, forKey: .trafficLightsHidden)
        if let personalize = try container.decodeIfPresent(Personalization.self, forKey: .personalize) {
            personalization = personalize
        } else if let legacy = try container.decodeIfPresent(GradientColors.self, forKey: .accentColors) {
            // Legacy `accentColors` (pre-"Personalize") was always a gradient.
            personalization = Personalization(background: .gradient(legacy))
        }
        style = try container.decodeIfPresent(String.self, forKey: .style)
        apps = try container.decodeIfPresent([String: AppOverride].self, forKey: .apps)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(scene, forKey: .scene)
        try container.encodeIfPresent(window, forKey: .window)
        try container.encodeIfPresent(alwaysOnTop, forKey: .alwaysOnTop)
        try container.encodeIfPresent(focused, forKey: .focused)
        try container.encodeIfPresent(focusable, forKey: .focusable)
        try container.encodeIfPresent(trafficLightsHidden, forKey: .trafficLightsHidden)
        try container.encodeIfPresent(personalization, forKey: .personalize)
        try container.encodeIfPresent(style, forKey: .style)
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

    /// Expands {{DS_FOLDER_ID}} and {{DS_PORT_BASE}} macros and resolves paths that may be
    /// given relative to the config file's directory: tab URLs, inject-script paths, path
    /// args, and the personalization image.
    mutating func resolveRelativePaths(
        configPath: String,
        resolvePathsForApp: (_ appName: String, _ projectDir: String?) -> [String] = { _, _ in [] }
    ) {
        let configDir = (configPath as NSString).deletingLastPathComponent
        let projectDir = (configDir as NSString).deletingLastPathComponent
        let resolve: (PaneConfig.SurfaceConfig) -> PaneConfig.SurfaceConfig = { surface in
            Self.resolveSurfaceConfig(surface, configDir: configDir, projectDir: projectDir,
                                      resolvePathsForApp: resolvePathsForApp)
        }
        if let scene {
            self.scene = scene.mappingSurfaces(resolve)
        }
        if case .image(let path)? = personalization?.background {
            personalization?.background = .image(Self.resolvePath(path, configDir: configDir))
        }
    }

    /// Resolves a filesystem path that may be relative to the config directory. Absolute
    /// paths (and `~`-rooted paths) are returned as-is (tilde expanded); anything else is
    /// taken relative to `configDir`.
    private static func resolvePath(_ path: String, configDir: String) -> String {
        let ns = path as NSString
        if ns.isAbsolutePath { return ns.standardizingPath }
        if path.hasPrefix("~") { return ns.expandingTildeInPath }
        let joined = (configDir as NSString).appendingPathComponent(path)
        return (joined as NSString).standardizingPath
    }

    /// Expands macros and resolves relative URLs, script paths, and path-typed args
    /// for a single surface config, relative to the config file's directory.
    private static func resolveSurfaceConfig(
        _ surface: PaneConfig.SurfaceConfig,
        configDir: String,
        projectDir: String,
        resolvePathsForApp: (_ appName: String, _ projectDir: String?) -> [String]
    ) -> PaneConfig.SurfaceConfig {
        var resolved = surface
        if let raw = surface.browser?.rawURLString {
            // Expand macros on the raw string BEFORE URL parsing to avoid double-encoding
            let expanded = MacroExpander.expandMacros(in: raw, folderPath: projectDir)
            resolved.browser?.initialUrl = PaneConfig.SurfaceConfig.parseURL(expanded)
            resolved.browser?.rawURLString = nil
        }
        if let url = resolved.browser?.initialUrl {
            resolved.browser?.initialUrl = Self.resolveURL(url, configDir: configDir).canonicalizedForBrowser
        }
        if let scripts = surface.browser?.injectScripts {
            resolved.browser?.injectScripts = scripts.map { Self.resolveURL($0, configDir: configDir) }
        }
        // Resolve args: expand macros and resolve declared path args
        if let args = resolved.args {
            let pathKeys: Set<String>
            if case .plugin(let name) = surface.kind {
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