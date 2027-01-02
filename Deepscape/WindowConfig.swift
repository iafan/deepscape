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
                                      debugDescription: "Expected one of text, press, keydown, keyup or pause."))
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

    /// The step as a person reads it: the text, or the key in brackets. nil for one that types nothing.
    private var label: String? {
        switch self {
        case .text(let text): text
        case .press(let key), .keydown(let key): "[\(key.name)]"
        case .keyup, .pause: nil
        }
    }

    /// Everything `steps` type, on one line.
    static func summary(_ steps: [SendStep]) -> String { steps.compactMap(\.label).joined(separator: " ") }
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

extension TabApp {
    /// Whether a tab of this kind renders into a `WKWebView` with its own web content process
    /// (a browser tab or a plugin app) — the tabs that can be recycled and suspended.
    var isWebBacked: Bool {
        switch self {
        case .browser, .plugin: return true
        case .new, .terminal, .detachedPlaceholder: return false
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
            // At most 3 decimal places, trailing zeros trimmed: "50%", "33.333%".
            var digits = String(format: "%.3f", p)
            while digits.hasSuffix("0") { digits.removeLast() }
            if digits.hasSuffix(".") { digits.removeLast() }
            try container.encode("\(digits)%")
        case .fraction(let num, let den):
            try container.encode("\(num)/\(den)")
        }
    }
}

/// One window: its identity, where it goes, and its content. The element of a `Workspace` —
/// the same shape in `session.json`, project configs and exported layouts.
struct WindowConfig: Codable {
    /// The window's stable identity. Opening a config updates the open window with this id
    /// instead of creating another; absent means the config opens a new window every time.
    var id: UUID?
    /// The window's title. Absent in a session means untitled; a config that omits it gets its
    /// file name when loaded.
    var title: String?
    /// The window's starting directory — the window-level counterpart of a terminal surface's
    /// `initialDir`. Terminals without their own start in it, and it's the project that
    /// `DS_PATH`, per-project plugin instances and the web scheme handler
    /// resolve against. A config that omits it gets the config's own project (the parent of
    /// `.deepscape/`).
    var initialDir: String?
    /// Where the window goes on each display it has lived on, most preferred first. See
    /// `WindowPlacements` for how one is chosen.
    var placements: [WindowPlacement]?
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
    /// The window's content: a uniform node tree (surface / split / group). Toolbar
    /// chrome lives on the group nodes, not the window. Absent means an empty group.
    var scene: PaneConfig?

    private enum CodingKeys: String, CodingKey {
        case id, title, initialDir, placements, alwaysOnTop, focused, focusable, trafficLightsHidden
        case personalization = "personalize"
        case style, apps, scene
    }

    init(
        id: UUID? = nil,
        title: String? = nil,
        initialDir: String? = nil,
        placements: [WindowPlacement]? = nil,
        scene: PaneConfig? = nil,
        alwaysOnTop: Bool? = nil,
        focused: Bool? = nil,
        focusable: Bool? = nil,
        trafficLightsHidden: Bool? = nil,
        personalization: Personalization? = nil,
        style: String? = nil,
        apps: [String: AppOverride]? = nil
    ) {
        self.id = id
        self.title = title
        self.initialDir = initialDir
        self.placements = placements
        self.scene = scene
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

    /// Resolves a URL that may be a bare file path, as `resolvePath` does; one with a scheme
    /// is returned as-is.
    private static func resolveURL(_ url: URL, configDir: String) -> URL {
        guard url.scheme == nil else { return url }
        let rawPath = url.relativeString.removingPercentEncoding
            ?? url.relativeString
        let whole = resolvePath(rawPath, configDir: configDir)
        // "page.html?theme=dark" is a page and its query, unless a file really has that name.
        guard url.query != nil || url.fragment != nil, !FileManager.default.fileExists(atPath: whole) else {
            return URL(fileURLWithPath: whole)
        }
        var components = URLComponents()
        components.scheme = "file"
        components.host = ""
        components.path = resolvePath(url.path, configDir: configDir)
        components.percentEncodedQuery = url.query(percentEncoded: true)
        components.percentEncodedFragment = url.fragment(percentEncoded: true)
        return components.url ?? URL(fileURLWithPath: whole)
    }

    /// Settles a window loaded from the config file at `configPath`: fills the title (the file
    /// name) and `initialDir` (the parent of `.deepscape/`) when omitted, resolves a relative
    /// `initialDir`, expands macros such as {{DS_FOLDER_ID}} against the project,
    /// and resolves paths given relative to the config file's directory: tab URLs,
    /// inject-script paths, terminal directories, path args, and the personalization's image or
    /// wallpaper app.
    mutating func resolveForConfigFile(
        at configPath: String,
        pathKeysForApp: (_ appName: String, _ projectDir: String?) -> [String] = { _, _ in [] }
    ) {
        let configDir = (configPath as NSString).deletingLastPathComponent
        if title == nil {
            title = ((configPath as NSString).lastPathComponent as NSString).deletingPathExtension
        }
        let projectDir = initialDir.map { Self.resolvePath($0, configDir: configDir) }
            ?? (configDir as NSString).deletingLastPathComponent
        initialDir = projectDir
        resolveContents(configDir: configDir, projectDir: projectDir, pathKeysForApp: pathKeysForApp)
    }

    /// Settles a layout opened from outside a project — a layout file, resolved against its
    /// folder, or the clipboard, against the home folder — as `resolveForConfigFile` does, but
    /// keeping the layout's own title and starting directory: a project config derives those
    /// from its place in `.deepscape/`, which a layout file elsewhere doesn't have. Macros
    /// expand against the layout's `initialDir`, else `baseDir`.
    mutating func resolveForLayout(
        baseDir: String,
        pathKeysForApp: (_ appName: String, _ projectDir: String?) -> [String]
    ) {
        initialDir = initialDir.map { Self.resolvePath($0, configDir: baseDir) }
        resolveContents(configDir: baseDir, projectDir: initialDir ?? baseDir, pathKeysForApp: pathKeysForApp)
    }

    /// Expands macros and resolves paths relative to `configDir` in every surface — tab URLs,
    /// inject-script paths, terminal directories, path args — and in the personalization's image
    /// or wallpaper app.
    private mutating func resolveContents(
        configDir: String,
        projectDir: String,
        pathKeysForApp: (_ appName: String, _ projectDir: String?) -> [String]
    ) {
        let resolve: (PaneConfig.SurfaceConfig) -> PaneConfig.SurfaceConfig = { surface in
            Self.resolveSurfaceConfig(surface, configDir: configDir, projectDir: projectDir,
                                      pathKeysForApp: pathKeysForApp)
        }
        if let scene {
            self.scene = scene.mappingSurfaces(resolve)
        }
        switch personalization?.background {
        case .image(let path)?:
            personalization?.background = .image(Self.resolvePath(path, configDir: configDir))
        case .wallpaper(var wallpaper)?:
            wallpaper.args = Self.resolveArgs(wallpaper.args, configDir: configDir, projectDir: projectDir,
                                              pathKeys: pathKeysForApp(wallpaper.app, projectDir))
            personalization?.background = .wallpaper(wallpaper)
        default:
            break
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

    /// Expands macros in a plugin app's args and resolves those that hold paths (`pathKeys`).
    private static func resolveArgs(
        _ args: [String: String],
        configDir: String,
        projectDir: String,
        pathKeys: [String]
    ) -> [String: String] {
        var resolved = args.mapValues { MacroExpander.expandMacros(in: $0, folderPath: projectDir) }
        for key in pathKeys {
            if let path = resolved[key] {
                resolved[key] = resolvePath(path, configDir: configDir)
            }
        }
        return resolved
    }

    /// Expands macros and resolves relative URLs, script paths, terminal directories, and
    /// path-typed args for a single surface config, relative to the config file's directory.
    private static func resolveSurfaceConfig(
        _ surface: PaneConfig.SurfaceConfig,
        configDir: String,
        projectDir: String,
        pathKeysForApp: (_ appName: String, _ projectDir: String?) -> [String]
    ) -> PaneConfig.SurfaceConfig {
        var resolved = surface
        if let raw = surface.browser?.rawURLString {
            // Expand macros on the raw string BEFORE URL parsing to avoid double-encoding
            let expanded = MacroExpander.expandMacros(in: raw, folderPath: projectDir)
            if PortMacros.hasMacro(expanded) {
                resolved.browser?.rawURLString = expanded
            } else {
                resolved.browser?.initialUrl = PaneConfig.SurfaceConfig.parseURL(expanded)
                resolved.browser?.rawURLString = nil
            }
        }
        if let url = resolved.browser?.initialUrl {
            resolved.browser?.initialUrl = Self.resolveURL(url, configDir: configDir).canonicalizedForBrowser
        }
        if let url = surface.browser?.currentUrl {
            resolved.browser?.currentUrl = Self.resolveURL(url, configDir: configDir)
        }
        if let scripts = surface.browser?.injectScripts {
            resolved.browser?.injectScripts = scripts.map { Self.resolveURL($0, configDir: configDir) }
        }
        if let dir = surface.terminal?.initialDir {
            resolved.terminal?.initialDir = Self.resolvePath(dir, configDir: configDir)
        }
        if let dir = surface.terminal?.currentDir {
            resolved.terminal?.currentDir = Self.resolvePath(dir, configDir: configDir)
        }
        if let args = resolved.args {
            let pathKeys: [String]
            if case .plugin(let name) = surface.kind {
                pathKeys = pathKeysForApp(name, projectDir)
            } else {
                pathKeys = []
            }
            resolved.args = Self.resolveArgs(args, configDir: configDir, projectDir: projectDir,
                                             pathKeys: pathKeys)
        }
        return resolved
    }
}