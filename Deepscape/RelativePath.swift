//
//  RelativePath.swift
//  Deepscape
//
//  Paths written from a folder, so that a layout file works wherever the folder is. `WindowConfig`
//  resolves them as the layout is opened.
//

import Foundation

enum RelativePath {
    /// `path` from `folder`, "." for the folder itself; nil when it's outside.
    static func of(_ path: String, in folder: String) -> String? {
        guard !folder.isEmpty else { return nil }
        let path = standardized(path), folder = standardized(folder)
        if path == folder { return "." }
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
    }

    /// A `file:` address inside `folder` as a relative one; nil for any other.
    static func of(_ url: URL, in folder: String) -> URL? {
        guard url.isFileURL, let path = of(url.path, in: folder) else { return nil }
        var components = URLComponents()
        // "a:b" alone would read as an address with the scheme "a".
        components.path = path.prefix { $0 != "/" }.contains(":") ? "./" + path : path
        components.percentEncodedQuery = url.query(percentEncoded: true)
        components.percentEncodedFragment = url.fragment(percentEncoded: true)
        return components.url
    }

    /// `path` in one spelling: "/private/tmp/a" is "/tmp/a", which `standardizingPath` sees to only for
    /// files that exist.
    static func standardized(_ path: String) -> String {
        let path = (path as NSString).standardizingPath
        let isAliased = ["/private/tmp", "/private/var", "/private/etc"].contains { (path + "/").hasPrefix($0 + "/") }
        return isAliased ? String(path.dropFirst("/private".count)) : path
    }
}

extension PaneConfig.SurfaceConfig {
    /// This surface with every path inside `folder` relative to it. `pathKeys` are the args of an app
    /// that hold paths (`PluginManager.pathKeys`).
    func withRelativePaths(to folder: String, pathKeys: (_ app: String) -> [String]) -> Self {
        func inside(_ path: String) -> String { RelativePath.of(path, in: folder) ?? path }
        func inside(_ url: URL) -> URL { RelativePath.of(url, in: folder) ?? url }
        var surface = self
        switch content {
        case .browser(var browser):
            browser.initialUrl = browser.initialUrl.map(inside)
            browser.currentUrl = browser.currentUrl.map(inside)
            browser.injectScripts = browser.injectScripts?.map(inside)
            surface.content = .browser(browser)
        case .terminal(var terminal):
            terminal.initialDir = terminal.initialDir.map(inside)
            terminal.currentDir = terminal.currentDir.map(inside)
            surface.content = .terminal(terminal)
        case .plugin(let app):
            for key in pathKeys(app) {
                if let path = surface.args?[key], !path.isEmpty { surface.args?[key] = inside(path) }
            }
        case .new, .detachedPlaceholder:
            break
        }
        return surface
    }
}
