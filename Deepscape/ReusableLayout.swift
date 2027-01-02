//
//  ReusableLayout.swift
//  Deepscape
//
//  An open tab's layout made to fit any project: paths relative to the project folder, ports by
//  name, and nothing that describes the moment it was saved. `LayoutFile.decode` is the way back,
//  given the folder of another project.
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

    /// A terminal's command, editable so that a server can be told its port.
    struct Command: Equatable, Identifiable {
        /// The terminal's place among the layout's surfaces.
        let id: Int
        let title: String
        var text: String
    }

    /// The tab as a layout file holds it, before it's fitted to a project.
    private let source: PaneConfig
    /// The args of an app that hold paths (`PluginManager.pathKeys`).
    private let pathKeys: (_ app: String) -> [String]

    private(set) var ports: [Port]
    var commands: [Command]

    /// `source` has its tab's own ports as macros already (`PaneConfig.withPortMacros`).
    init(_ source: PaneConfig, pathKeys: @escaping (_ app: String) -> [String]) {
        self.source = source
        self.pathKeys = pathKeys
        let surfaces = source.allSurfaces
        commands = surfaces.enumerated().compactMap { index, surface in
            surface.terminal?.command.map {
                Command(id: index, title: surface.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Terminal", text: $0)
            }
        }
        ports = []
        for number in surfaces.flatMap(\.localPorts) where !ports.contains(where: { $0.number == number }) {
            ports.append(Port(number: number, isOwn: false))
        }
        // A port the command sets can be changed in both places at once; one it doesn't mention is
        // the server's own default, so changing only the address would break it.
        for port in ports where commands.contains(where: { $0.text.range(ofNumber: port.number) != nil }) {
            setOwn(true, port: port.number)
        }
    }

    // MARK: - Ports

    /// The name each of the tab's own ports gets: the first ones the layout doesn't use yet.
    private var portNames: [Int: String] {
        let used = source.allSurfaces.flatMap(\.portTexts)
        let free = PortMacros.names.filter { name in !used.contains { PortMacros.isUsed(name, in: $0) } }
        return Dictionary(uniqueKeysWithValues: zip(ports.filter(\.isOwn).map(\.number), free))
    }

    /// The variable that holds `port` in the tab's terminals, when it's one of its own.
    func variable(for port: Int) -> String? { portNames[port].map { "$" + $0 } }

    /// Whether a command uses the variable of `port`, so that its server will listen there.
    func isPassedOn(_ port: Int) -> Bool {
        guard let name = portNames[port] else { return false }
        return commands.contains { PortMacros.isUsed(name, in: $0.text) }
    }

    /// Give each tab its own port in place of `port`, or keep the number. The commands follow.
    mutating func setOwn(_ isOwn: Bool, port number: Int) {
        guard let index = ports.firstIndex(where: { $0.number == number }),
              ports[index].isOwn != isOwn else { return }
        // Names go by position, so changing one port can rename the others: put all numbers back,
        // then name them again.
        for (number, name) in portNames {
            for i in commands.indices {
                commands[i].text = commands[i].text.replacing(variable: name, with: String(number))
            }
        }
        ports[index].isOwn = isOwn
        for (number, name) in portNames {
            for i in commands.indices {
                commands[i].text = commands[i].text.replacing(number: number, with: "$" + name)
            }
        }
    }

    // MARK: - Paths

    /// A first guess at the project's folder: the one that holds the most of the tab's paths, and the
    /// deepest of those, so that a stray file elsewhere doesn't matter. nil when only folders that hold
    /// all kinds of things would do, such as the home folder.
    var suggestedFolder: String? {
        let folders = source.allSurfaces.flatMap { folders(in: $0) }
        let candidates = Set(folders.flatMap { a in folders.map { Self.commonFolder(a, $0) } })
            .filter { !Self.isCatchAll($0) }
        func rank(_ folder: String) -> (held: Int, depth: Int) {
            (folders.filter { Self.relative($0, to: folder) != nil }.count, (folder as NSString).pathComponents.count)
        }
        return candidates.sorted().max { rank($0) < rank($1) }
            ?? source.allSurfaces.lazy.compactMap { $0.terminal?.currentDir }.first { !Self.isCatchAll($0) }
    }

    private static func commonFolder(_ a: String, _ b: String) -> String {
        NSString.path(withComponents: zip((a as NSString).pathComponents, (b as NSString).pathComponents)
            .prefix { $0 == $1 }.map(\.0))
    }

    /// Whether `folder` is no one project's: the home folder or one around it, its standard folders, or
    /// a top-level one such as "/etc".
    private static func isCatchAll(_ folder: String) -> Bool {
        if relative(NSHomeDirectory(), to: folder) != nil { return true }
        if (folder as NSString).pathComponents.count <= 2 { return true }
        return ["Desktop", "Documents", "Downloads", "Library"].contains(relative(folder, to: NSHomeDirectory()))
    }

    private func folders(in surface: PaneConfig.SurfaceConfig) -> [String] {
        let files = ([surface.browser?.initialUrl, surface.browser?.currentUrl].compactMap { $0 })
            .filter(\.isFileURL).map { ($0.path as NSString).deletingLastPathComponent }
        let args = pathArgs(of: surface).map { path in
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
            return isFolder.boolValue ? path : (path as NSString).deletingLastPathComponent
        }
        return (files + args + [surface.terminal?.initialDir].compactMap { $0 })
            .map(Self.standardized)
    }

    private func pathArgs(of surface: PaneConfig.SurfaceConfig) -> [String] {
        guard case .plugin(let app) = surface.kind, let args = surface.args else { return [] }
        return pathKeys(app).compactMap { args[$0] }.filter { ($0 as NSString).isAbsolutePath }
    }

    /// What the layout would keep as it is with `folder` as the project's, and so share between all
    /// tabs made from it: paths outside the folder, and commands that spell it out. None until there's
    /// a folder to compare with.
    func fixedPaths(folder: String) -> [String] {
        guard !folder.isEmpty else { return [] }
        var found: [String] = []
        for surface in source.allSurfaces {
            let urls = [surface.browser?.initialUrl].compactMap { $0 } + (surface.browser?.injectScripts ?? [])
            let paths = urls.filter(\.isFileURL).map(\.path) + pathArgs(of: surface)
                + [surface.terminal?.initialDir].compactMap { $0 }
            found += paths.filter { Self.relative($0, to: folder) == nil }
        }
        found += commands.map(\.text).filter { $0.contains(folder) }
        return found.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// `path` from `folder`, "." for the folder itself; nil when it's outside.
    static func relative(_ path: String, to folder: String) -> String? {
        guard !folder.isEmpty else { return nil }
        let path = standardized(path), folder = standardized(folder)
        if path == folder { return "." }
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
    }

    /// `path` in one spelling: "/private/tmp/a" is "/tmp/a", which `standardizingPath` sees to only for
    /// files that exist.
    private static func standardized(_ path: String) -> String {
        let path = (path as NSString).standardizingPath
        let isAliased = ["/private/tmp", "/private/var", "/private/etc"].contains { (path + "/").hasPrefix($0 + "/") }
        return isAliased ? String(path.dropFirst("/private".count)) : path
    }

    // MARK: - Layout

    /// The layout for a project in `folder`.
    func layout(folder: String) -> PaneConfig {
        let scopes = Set(source.allSurfaces.compactMap(\.targetScope))
        var index = -1
        // Visits surfaces in the order of `allSurfaces`, which `Command.id` counts in.
        let fitted = source.mappingSurfaces { surface in
            index += 1
            return fit(surface, index: index, folder: folder, scopes: scopes)
        }
        // The tab is named after its project when it's made.
        return fitted.withoutMoment().titled(nil)
    }

    private func fit(_ surface: PaneConfig.SurfaceConfig, index: Int, folder: String,
                     scopes: Set<String>) -> PaneConfig.SurfaceConfig {
        var surface = surface
        surface.detachLinkID = nil
        if let target = surface.target, !scopes.contains(target.scope) { surface.target = nil }
        switch surface.content {
        case .browser(var browser):
            fit(&browser, folder: folder)
            surface.browser = browser
        case .terminal(var terminal):
            terminal.command = commands.first { $0.id == index }?.text ?? terminal.command
            terminal.initialDir = terminal.initialDir.map { Self.relative($0, to: folder) ?? $0 }
            // Where the shell was is of the moment; the project folder is where it starts.
            terminal.currentDir = terminal.initialDir == nil ? "." : nil
            surface.terminal = terminal
        case .plugin(let app):
            for key in pathKeys(app) {
                if let path = surface.args?[key], let inside = Self.relative(path, to: folder) {
                    surface.args?[key] = inside
                }
            }
        case .detachedPlaceholder:
            // Its content is in another window, and not part of this layout.
            surface.content = .new
        case .new:
            break
        }
        surface.args = surface.args?.mapValues(namingPorts)
        return surface
    }

    private func fit(_ browser: inout PaneConfig.SurfaceConfig.Browser, folder: String) {
        browser.injectScripts = browser.injectScripts?.map { Self.relativeURL($0, folder: folder) ?? $0 }
        if let url = browser.initialUrl {
            let named = browser.rawURLString ?? namingPorts(url.absoluteString)
            browser.rawURLString = PortMacros.hasMacro(named) ? named : nil
            if let inside = Self.relativeURL(url, folder: folder) { browser.initialUrl = inside }
        }
        // An unpinned tab keeps its page only if it belongs to the project.
        if let url = browser.currentUrl {
            if let inside = Self.relativeURL(url, folder: folder) {
                browser.currentUrl = inside
            } else if url.host.map(PortMacros.isLocal) == true {
                let named = browser.rawCurrentURLString ?? namingPorts(url.absoluteString)
                browser.rawCurrentURLString = PortMacros.hasMacro(named) ? named : nil
            } else {
                browser.currentUrl = nil
                browser.rawCurrentURLString = nil
            }
        }
    }

    private func namingPorts(_ text: String) -> String {
        portNames.reduce(text) { text, port in
            PortMacros.replacePort(in: text) { $0 == port.key ? "{{\(port.value)}}" : nil } ?? text
        }
    }

    /// A `file:` address inside `folder` as a relative one; nil for any other.
    private static func relativeURL(_ url: URL, folder: String) -> URL? {
        guard url.isFileURL, let path = relative(url.path, to: folder) else { return nil }
        var components = URLComponents()
        // "a:b" alone would read as an address with the scheme "a".
        components.path = path.prefix { $0 != "/" }.contains(":") ? "./" + path : path
        components.percentEncodedQuery = url.query(percentEncoded: true)
        components.percentEncodedFragment = url.fragment(percentEncoded: true)
        return components.url
    }
}

private extension PaneConfig.SurfaceConfig {
    /// The texts an assigned port's name can be in.
    var portTexts: [String] {
        [browser?.rawURLString, browser?.rawCurrentURLString, terminal?.command].compactMap { $0 }
            + (args.map { Array($0.values) } ?? [])
    }

    /// The port numbers in this surface's addresses on this Mac, in order.
    var localPorts: [Int] {
        // The raw text, where there is one, has a macro: that address is on an own port already.
        let addresses = [browser?.rawURLString ?? browser?.initialUrl?.absoluteString,
                         browser?.rawCurrentURLString ?? browser?.currentUrl?.absoluteString].compactMap { $0 }
            + (args ?? [:]).sorted { $0.key < $1.key }.map(\.value)
        return addresses.compactMap(PortMacros.localPort)
    }
}

private extension PaneConfig {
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
