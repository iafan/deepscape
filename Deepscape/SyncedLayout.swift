//
//  SyncedLayout.swift
//  Deepscape
//
//  What a tab kept in a file (`LayoutSync`) writes there, and which of its commands and pages may
//  start by themselves. The file may come from someone else, as part of a cloned repository, so
//  those the user hasn't started or put there themselves wait behind their cards.
//

import CryptoKit
import Foundation

enum SyncedLayout {
    /// The file a project's layout is kept in unless the user picks another.
    static let defaultName = "deepscape.local.json"

    /// An open tab's layout as its file in `folder` holds it. The same tab always gives the same
    /// text, so that the file changes only when the tab does.
    static func fileForm(_ tab: PaneConfig, folder: String) -> PaneConfig {
        let pathKeys = pathKeys(folder: folder)
        var scopes: [String: String] = [:]
        return tab.withPortMacros()
            .mappingSurfaces { surface in
                var surface = surface
                // Only an address with a port's name is its raw text; any other may be made relative.
                if let raw = surface.browser?.rawURLString, !PortMacros.hasMacro(raw) {
                    surface.browser?.rawURLString = nil
                }
                return surface.withRelativePaths(to: folder, pathKeys: pathKeys)
            }
            .withFreshTargetScopes(&scopes) { "link-\($0 + 1)" }
            .withoutWindowState()
    }

    static func data(_ tab: PaneConfig, folder: String) -> Data? {
        fileForm(tab, folder: folder).layoutJSON(sortedKeys: true)
    }

    /// Identifies what a file holds, however it's formatted: reformatting one is no change to its layout.
    static func contentHash(_ file: Data) -> String {
        let plain = (try? JSONSerialization.jsonObject(with: file))
            .flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .fragmentsAllowed]) }
        return hash(plain ?? file)
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func pathKeys(folder: String) -> (_ app: String) -> [String] {
        { PluginManager.shared.pathKeys(appName: $0, projectDir: folder) }
    }

    // MARK: - Approval

    /// The approval keys of what `tab` has that could start by itself, leaving out what still waits
    /// for approval.
    static func approved(in tab: PaneConfig, folder: String) -> Set<String> {
        Set(zip(tab.allSurfaces, fileForm(tab, folder: folder).allSurfaces)
            .compactMap { $0.needsApproval ? nil : approvalKey($1) })
    }

    /// `tab` with everything that could start by itself waiting, except what has a key in `approved`.
    static func holding(_ tab: PaneConfig, folder: String, approved: Set<String>) -> PaneConfig {
        var keys = fileForm(tab, folder: folder).allSurfaces.map(approvalKey).makeIterator()
        return tab.mappingSurfaces { surface in
            var surface = surface
            // The iterator gives an optional of an optional: nil inside is a surface with nothing to start.
            if let key = keys.next() ?? nil { surface.needsApproval = !approved.contains(key) }
            return surface
        }
    }

    /// Identifies what a surface starts, as its file has it: a command with its folder and keystrokes,
    /// or an address with its injected scripts. A hash, which keeps secrets in a command out of the
    /// database. nil for a surface that starts nothing of its own.
    private static func approvalKey(_ surface: PaneConfig.SurfaceConfig) -> String? {
        var parts: [String]
        switch surface.content {
        case .terminal(let terminal):
            guard terminal.command != nil || terminal.sendSequence != nil else { return nil }
            let keys = terminal.sendSequence?.layoutJSON(sortedKeys: true).flatMap { String(data: $0, encoding: .utf8) }
            parts = ["run", terminal.command ?? "", terminal.initialDir ?? terminal.currentDir ?? "", keys ?? ""]
        case .browser(let browser):
            guard let address = browser.rawURLString ?? browser.initialUrl?.relativeString
                    ?? browser.rawCurrentURLString ?? browser.currentUrl?.relativeString else { return nil }
            parts = ["open", address] + (browser.injectScripts ?? []).map(\.relativeString)
        case .plugin, .new, .detachedPlaceholder:
            return nil
        }
        // Counted, so that no two lists of parts give the same text.
        return hash(Data(parts.map { "\($0.utf8.count):\($0)" }.joined().utf8))
    }
}

private extension PaneConfig {
    /// This layout without what ties it to its window: which pane is focused, and links to tabs
    /// popped out of it.
    func withoutWindowState() -> PaneConfig {
        switch self {
        case .surface(var surface):
            surface.detachLinkID = nil
            if surface.content == .detachedPlaceholder { surface.content = .new }
            return .surface(surface)
        case .split(var split):
            split.detachLinkID = nil
            split.children = split.children.map { $0.withoutWindowState() }
            return .split(split)
        case .group(var group):
            group.detachLinkID = nil
            group.active = nil
            group.children = group.children.map { $0.withoutWindowState() }
            return .group(group)
        }
    }
}
