//
//  ReusableLayout.swift
//  Deepscape
//
//  An open tab's layout made to fit any project: paths relative to the project folder, ports by
//  name, and nothing that describes the moment it was saved. Everything a tab in it starts with can be
//  edited before it's saved. `LayoutFile.decode` is the way back, given the folder of another project.
//

import Foundation

struct ReusableLayout {
    /// A port in the tab's local addresses, and whether each tab made from the layout gets its own in
    /// its place.
    struct Port: Equatable, Identifiable {
        let number: Int
        var isOwn: Bool
        var id: Int { number }
    }

    /// A change to one tab of the layout.
    enum Edit: Equatable {
        /// Empty for an automatic one.
        case title(String)
        case address(String)
        case autoOpen(Bool)
        case directory(String)
        case command(String)
        case autorun(Bool)
        case arg(key: String, value: String)
    }

    /// The layout as it's being edited. Addresses are text in `rawURLString` and `rawCurrentURLString`,
    /// so that they can be anything while they're typed; `layout` makes them what a file has.
    private(set) var tree: PaneConfig
    private(set) var ports: [Port] = []
    /// The project folder, which paths inside it are relative to; empty when there's none yet.
    private(set) var folder = ""

    /// The args of an app that hold paths (`PluginManager.pathKeys`).
    private let pathKeys: (_ app: String) -> [String]
    /// The name each of the tab's own ports has in the layout's texts.
    private var portNames: [Int: String] = [:]
    /// Names the layout had from the start, for ports the open tab has already.
    private let reservedNames: Set<String>

    /// `source` has its tab's own ports as macros already (`PaneConfig.withPortMacros`). Without a
    /// `folder`, the suggested one is used.
    init(_ source: PaneConfig, folder: String? = nil, pathKeys: @escaping (_ app: String) -> [String]) {
        self.pathKeys = pathKeys
        let scopes = Set(source.allSurfaces.compactMap(\.targetScope))
        // The tab is named after its project when it's made.
        tree = source.mappingSurfaces { $0.prepared(scopes: scopes) }.withoutMoment().titled(nil)
        let texts = tree.allSurfaces.flatMap { $0.addresses + [$0.terminal?.command].compactMap { $0 } }
        reservedNames = Set(PortMacros.names.filter { name in texts.contains { PortMacros.isUsed(name, in: $0) } })
        setFolder(folder ?? Self.suggestFolder(source, pathKeys: pathKeys) ?? "")
        refreshPorts()
        // A port the command sets can be changed in both places at once; one it doesn't mention is
        // the server's own default, so changing only the address would break it.
        for port in ports where commands.contains(where: { $0.range(ofNumber: port.number) != nil }) {
            setOwn(true, port: port.number)
        }
    }

    private var commands: [String] { tree.allSurfaces.compactMap { $0.terminal?.command } }

    // MARK: - Editing

    /// Change the tab at `path`: the place of each node in the one around it, from the root.
    mutating func apply(_ edit: Edit, at path: [Int]) {
        tree = tree.updating(at: path[...]) { node in
            if case .title(let title) = edit { return node.titled(title.isEmpty ? nil : title) }
            guard case .surface(var surface) = node else { return node }
            switch edit {
            case .title: break
            case .address(let text):
                if surface.browser?.rawURLString == nil, surface.browser?.rawCurrentURLString != nil {
                    surface.browser?.rawCurrentURLString = text
                } else {
                    surface.browser?.rawURLString = text
                }
            case .autoOpen(let isOn): surface.browser?.autoOpen = isOn
            case .directory(let path): surface.terminal?.initialDir = path.isEmpty ? "." : path
            case .command(let text): surface.terminal?.command = text
            case .autorun(let isOn): surface.terminal?.autorun = isOn
            case .arg(let key, let value):
                // An emptied path is the project folder itself, as an emptied directory is.
                let isProject = value.isEmpty && Self.isInProject(path: surface.args?[key] ?? "/")
                    && pathKeys(surface.appName ?? "").contains(key)
                surface.args = (surface.args ?? [:]).merging([key: isProject ? "." : value]) { $1 }
            }
            return .surface(surface)
        }
    }

    // MARK: - Paths

    /// Make paths relative to another project folder; they go on naming the same places.
    mutating func setFolder(_ new: String) {
        let old = folder
        folder = new
        func path(_ text: String) -> String {
            let full = Self.isInProject(path: text) && !old.isEmpty
                ? RelativePath.standardized((old as NSString).appendingPathComponent(text)) : text
            return RelativePath.of(full, in: new) ?? full
        }
        func address(_ text: String) -> String {
            var url = Self.url(text)
            if Self.isInProject(address: text), !old.isEmpty, let relative = url {
                var components = URLComponents()
                components.scheme = "file"
                components.host = ""
                components.path = RelativePath.standardized((old as NSString).appendingPathComponent(relative.path))
                components.percentEncodedQuery = relative.query(percentEncoded: true)
                components.percentEncodedFragment = relative.fragment(percentEncoded: true)
                url = components.url
            }
            guard let url, url.isFileURL else { return text }
            return RelativePath.of(url, in: new)?.relativeString ?? url.absoluteString
        }
        let pathKeys = pathKeys
        tree = tree.mappingSurfaces { original in
            var surface = original
            surface.browser?.rawURLString = original.browser?.rawURLString.map(address)
            surface.browser?.rawCurrentURLString = original.browser?.rawCurrentURLString.map(address)
            surface.browser?.injectScripts = original.browser?.injectScripts?
                .map { Self.url(address($0.relativeString)) ?? $0 }
            surface.terminal?.initialDir = original.terminal?.initialDir.map(path)
            for key in pathKeys(surface.appName ?? "") {
                if let value = surface.args?[key], !value.isEmpty { surface.args?[key] = path(value) }
            }
            return surface
        }
    }

    /// Whether `path`, as a file has it, is one from the project folder.
    static func isInProject(path: String) -> Bool { !path.hasPrefix("/") && !path.hasPrefix("~") }

    /// Whether `address`, as a file has it, is a path from the project folder: one with no scheme.
    static func isInProject(address: String) -> Bool {
        !address.isEmpty && isInProject(path: address)
            && address.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*:"#, options: .regularExpression) == nil
    }

    private static func url(_ text: String) -> URL? {
        URL(string: text)
            ?? text.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap(URL.init(string:))
    }

    /// The folder that holds the most of the tab's paths, and the deepest of those, so that a stray file
    /// elsewhere doesn't matter. nil when only folders that hold all kinds of things would do, such as
    /// the home folder.
    static func suggestFolder(_ source: PaneConfig, pathKeys: (_ app: String) -> [String]) -> String? {
        let folders = source.allSurfaces.flatMap { folders(in: $0, pathKeys: pathKeys) }
        let candidates = Set(folders.flatMap { a in folders.map { commonFolder(a, $0) } }).filter { !isCatchAll($0) }
        func rank(_ folder: String) -> (held: Int, depth: Int) {
            (folders.filter { RelativePath.of($0, in: folder) != nil }.count,
             (folder as NSString).pathComponents.count)
        }
        return candidates.sorted().max { rank($0) < rank($1) }
            ?? source.allSurfaces.lazy.compactMap { $0.terminal?.currentDir }.first { !isCatchAll($0) }
    }

    private static func commonFolder(_ a: String, _ b: String) -> String {
        NSString.path(withComponents: zip((a as NSString).pathComponents, (b as NSString).pathComponents)
            .prefix { $0 == $1 }.map(\.0))
    }

    /// Whether `folder` is no one project's: the home folder or one around it, its standard folders, or
    /// a top-level one such as "/etc".
    private static func isCatchAll(_ folder: String) -> Bool {
        if RelativePath.of(NSHomeDirectory(), in: folder) != nil { return true }
        if (folder as NSString).pathComponents.count <= 2 { return true }
        return ["Desktop", "Documents", "Downloads", "Library"].contains(RelativePath.of(folder, in: NSHomeDirectory()))
    }

    private static func folders(in surface: PaneConfig.SurfaceConfig,
                                pathKeys: (_ app: String) -> [String]) -> [String] {
        let files = ([surface.browser?.initialUrl, surface.browser?.currentUrl].compactMap { $0 })
            .filter(\.isFileURL).map { ($0.path as NSString).deletingLastPathComponent }
        let args = pathKeys(surface.appName ?? "").compactMap { surface.args?[$0] }
            .filter { ($0 as NSString).isAbsolutePath }
            .map { path in
                var isFolder: ObjCBool = false
                FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
                return isFolder.boolValue ? path : (path as NSString).deletingLastPathComponent
            }
        return (files + args + [surface.terminal?.initialDir].compactMap { $0 }).map(RelativePath.standardized)
    }

    // MARK: - Ports

    /// The name that takes the place of `port`, when each tab gets its own.
    func name(for port: Int) -> String? { portNames[port] }

    /// Give each tab its own port in place of `port`, or keep the number.
    mutating func setOwn(_ isOwn: Bool, port number: Int) {
        renamingPorts { layout in
            guard let index = layout.ports.firstIndex(where: { $0.number == number }) else { return }
            layout.ports[index].isOwn = isOwn
        }
    }

    /// Bring `ports` in line with the addresses, after they were edited.
    mutating func refreshPorts() {
        renamingPorts { layout in
            let found = layout.tree.allSurfaces.flatMap(\.addresses).compactMap(PortMacros.localPort)
            let commands = layout.commands
            layout.ports.removeAll { port in
                !found.contains(port.number)
                    && !(port.isOwn && commands.contains { $0.range(ofNumber: port.number) != nil })
            }
            for number in found where !layout.ports.contains(where: { $0.number == number }) {
                layout.ports.append(Port(number: number, isOwn: false))
            }
        }
    }

    /// Change `ports` with all numbers back in the texts, and then name them again: names go by
    /// position, so one port's choice can rename the others.
    private mutating func renamingPorts(_ change: (inout ReusableLayout) -> Void) {
        let names = portNames
        mapTexts(address: { text in
            names.reduce(text) { $0.replacingOccurrences(of: "{{\($1.value)}}", with: String($1.key)) }
        }, command: { text in
            names.reduce(text) { $0.replacing(variable: $1.value, with: String($1.key)) }
        })
        change(&self)
        let free = PortMacros.names.filter { !reservedNames.contains($0) }
        portNames = Dictionary(uniqueKeysWithValues: zip(ports.filter(\.isOwn).map(\.number), free))
        let new = portNames
        mapTexts(address: { text in
            PortMacros.replacePort(in: text) { port in new[port].map { "{{\($0)}}" } } ?? text
        }, command: { text in
            new.reduce(text) { $0.replacing(number: $1.key, with: "$" + $1.value) }
        })
    }

    private mutating func mapTexts(address: (String) -> String, command: (String) -> String) {
        tree = tree.mappingSurfaces { original in
            var surface = original
            surface.browser?.rawURLString = original.browser?.rawURLString.map(address)
            surface.browser?.rawCurrentURLString = original.browser?.rawCurrentURLString.map(address)
            surface.terminal?.command = original.terminal?.command.map(command)
            surface.args = original.args?.mapValues(address)
            return surface
        }
    }

    // MARK: - Layout

    /// The layout as its file has it.
    var layout: PaneConfig { tree.mappingSurfaces(Self.finished) }

    private static func finished(_ surface: PaneConfig.SurfaceConfig) -> PaneConfig.SurfaceConfig {
        var surface = surface
        if var browser = surface.browser {
            (browser.initialUrl, browser.rawURLString) = finished(address: browser.rawURLString)
            (browser.currentUrl, browser.rawCurrentURLString) = finished(address: surface.page)
            if browser.autoOpen != true { browser.autoOpen = nil }
            surface.browser = browser
        }
        if var terminal = surface.terminal {
            let command = terminal.command?.trimmingCharacters(in: .whitespaces) ?? ""
            terminal.command = command.isEmpty ? nil : command
            if command.isEmpty || terminal.autorun != true { terminal.autorun = nil }
            surface.terminal = terminal
        }
        surface.args = surface.args?.filter { !$0.value.isEmpty }
        return surface
    }

    /// An address as a URL, or as its text while it has a port's name, which no `URL` can hold.
    private static func finished(address text: String?) -> (URL?, String?) {
        var text = text?.trimmingCharacters(in: .whitespaces) ?? ""
        if text.isEmpty { return (nil, nil) }
        // "localhost:3000" would otherwise be an address with the scheme "localhost".
        if text.range(of: #"^[\w.\-]+:(\d|\{\{)"#, options: .regularExpression) != nil { text = "http://" + text }
        if PortMacros.hasMacro(text) { return (nil, text) }
        return url(text).map { ($0.canonicalizedForBrowser, nil) } ?? (nil, text)
    }
}

extension PaneConfig.SurfaceConfig {
    /// The app that shows this surface, when it's a plugin app's.
    var appName: String? {
        if case .plugin(let name) = content { return name }
        return nil
    }

    /// The page an unpinned tab of a `ReusableLayout` keeps: not a file outside the project.
    var page: String? { browser?.rawCurrentURLString.flatMap { $0.hasPrefix("file:") ? nil : $0 } }

    /// The texts of a `ReusableLayout` that can be an address on one of the tab's ports.
    fileprivate var addresses: [String] {
        [browser?.rawURLString, page].compactMap { $0 } + (args ?? [:]).sorted { $0.key < $1.key }.map(\.value)
    }

    /// This surface as a `ReusableLayout` starts with it. `scopes` are those of the layout's openers.
    fileprivate func prepared(scopes: Set<String>) -> Self {
        var surface = self
        surface.detachLinkID = nil
        if let target = surface.target, !scopes.contains(target.scope) { surface.target = nil }
        switch surface.content {
        case .browser(var browser):
            browser.rawURLString = browser.rawURLString ?? browser.initialUrl?.absoluteString
            // An unpinned tab keeps its page only if it can belong to the project: a file, or an address
            // on this Mac.
            let keepsPage = browser.currentUrl.map { $0.isFileURL || $0.host.map(PortMacros.isLocal) == true } ?? true
            browser.rawCurrentURLString = browser.rawURLString == nil && keepsPage
                ? browser.rawCurrentURLString ?? browser.currentUrl?.absoluteString : nil
            (browser.initialUrl, browser.currentUrl) = (nil, nil)
            surface.content = .browser(browser)
        case .terminal(var terminal):
            // Where the shell was is of the moment; the project folder is where it starts.
            terminal.currentDir = terminal.initialDir == nil ? "." : nil
            surface.content = .terminal(terminal)
        case .detachedPlaceholder:
            // Its content is in another window, and not part of this layout.
            surface.content = .new
        case .plugin, .new:
            break
        }
        return surface
    }
}

private extension PaneConfig {
    /// This layout with the node at `path` changed.
    func updating(at path: ArraySlice<Int>, _ change: (PaneConfig) -> PaneConfig) -> PaneConfig {
        guard let index = path.first else { return change(self) }
        guard children.indices.contains(index) else { return self }
        let child = children[index].updating(at: path.dropFirst(), change)
        switch self {
        case .surface: return self
        case .split(var split):
            split.children[index] = child
            return .split(split)
        case .group(var group):
            group.children[index] = child
            return .group(group)
        }
    }

    /// This layout without automatic titles, which regenerate, and without selections.
    func withoutMoment() -> PaneConfig {
        let base = autoTitle == true ? titled(nil) : self
        switch base {
        case .surface:
            return base
        case .split(var split):
            split.detachLinkID = nil
            split.children = split.children.map { $0.withoutMoment() }
            return .split(split)
        case .group(var group):
            group.detachLinkID = nil
            group.selected = nil
            group.active = nil
            group.children = group.children.map { $0.withoutMoment() }
            return .group(group)
        }
    }
}

extension PaneConfig {
    /// This layout as a tab named `title`, or with an automatic title for nil.
    func titled(_ title: String?) -> PaneConfig {
        switch self {
        case .surface(var surface):
            (surface.title, surface.autoTitle) = (title, nil)
            return .surface(surface)
        case .split(var split):
            (split.title, split.autoTitle) = (title, nil)
            return .split(split)
        case .group(var group):
            (group.title, group.autoTitle) = (title, nil)
            return .group(group)
        }
    }
}

private extension String {
    func range(ofNumber number: Int) -> Range<Index>? {
        range(of: #"(?<![\w.])\#(number)(?![\w.])"#, options: .regularExpression)
    }

    func replacing(number: Int, with text: String) -> String {
        replacingOccurrences(of: #"(?<![\w.])\#(number)(?![\w.])"#,
                             with: NSRegularExpression.escapedTemplate(for: text), options: .regularExpression)
    }

    func replacing(variable name: String, with text: String) -> String {
        replacingOccurrences(of: #"\$(\#(name)\b|\{\#(name)\})"#,
                             with: NSRegularExpression.escapedTemplate(for: text), options: .regularExpression)
    }
}
