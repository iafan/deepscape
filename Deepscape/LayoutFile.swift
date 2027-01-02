//
//  LayoutFile.swift
//  Deepscape
//
//  A layout read from a file or the clipboard, as what it holds — whole windows or one
//  tab's content — independent of where it's opened. Each opener asks for the form it
//  places: `asWindows` for new windows, `asTabContent` for a tab.
//

import Foundation

enum LayoutFile {
    /// A session or window export: a `Workspace`'s windows.
    case windows([WindowConfig])
    /// A tab export: a bare `PaneConfig`.
    case tab(PaneConfig)

    /// Decode a layout, resolved against `baseDir` (see `WindowConfig.resolveForLayout`): the
    /// layout file's folder, or the home folder for the clipboard. Every opener opens the
    /// layout as a copy, so its named-target scopes are made fresh (see
    /// `withFreshTargetScopes`). Throws a `LayoutError` when the data isn't a valid layout.
    static func decode(from data: Data, baseDir: String) throws -> LayoutFile {
        var freshScopes: [String: String] = [:]
        func settle(_ window: WindowConfig) -> WindowConfig {
            var window = window
            window.resolveForLayout(baseDir: baseDir, pathKeysForApp: PluginManager.shared.pathKeys)
            window.scene = window.scene?.withFreshTargetScopes(&freshScopes)
            return window
        }
        if topLevelIsPaneConfig(data) {
            // Resolution works on a window; a tab's content is resolved as a window's scene.
            return .tab(settle(WindowConfig(scene: try PaneConfig.read(from: data))).sceneNode)
        }
        let windows = try Workspace.read(from: data).windows
        guard !windows.isEmpty else { throw LayoutError(message: "It has no windows.") }
        return .windows(windows.map(settle))
    }

    /// The layout as windows to open. A tab's content opens as the one tab of a new window's
    /// group: as the window's root itself, a split would leave the window without a tab bar
    /// to drag it from.
    var asWindows: [WindowConfig] {
        switch self {
        case .windows(let windows): return windows
        case .tab(let pane):
            return [WindowConfig(scene: .group(PaneConfig.GroupConfig(children: [pane.claimingPorts()])))]
        }
    }

    /// The layout as one tab's content; a window layout contributes its first window's scene. A
    /// window's group with a single tab is there only to hold that tab, so the tab itself is
    /// taken: kept, the group would nest a second tab bar, or an invisible one if it's hidden.
    var asTabContent: PaneConfig {
        switch self {
        case .windows(let windows):
            let scene = (windows.first ?? WindowConfig()).sceneNode
            if case .group(let group) = scene, group.children.count == 1 {
                return group.children[0].claimingPorts()
            }
            return scene.claimingPorts()
        case .tab(let pane):
            return pane.claimingPorts()
        }
    }

    /// A layout file is a `Workspace` unless its top level is a pane node (identified by a
    /// `type` discriminator), in which case it's a bare `PaneConfig`.
    private static func topLevelIsPaneConfig(_ data: Data) -> Bool {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["type"] is String
    }
}
