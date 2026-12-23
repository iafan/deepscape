//
//  TerminalPaneProcesses.swift
//  Deepscape
//
//  Which terminal pane a process belongs to, found by walking the process tree up to the process
//  Deepscape spawned for the pane. Shared by the process monitor, which names processes after
//  their pane, and automation, which names the tab a request comes from.
//

import AppKit

enum TerminalPaneProcesses {
    /// Every live surface's location, keyed by surface id: its window's title, then the
    /// display title of each tab on the way down to it (see `PaneNode.tabPaths`), e.g.
    /// `["Deepscape", "Group", "Terminal"]`. Labels mirror the Layout Tree window's window
    /// and tab rows. Built in one pass per refresh and shared by the web/plugin and terminal
    /// naming, so both agree on what a tab is called.
    static func surfaceLocations() -> [UUID: [String]] {
        var map: [UUID: [String]] = [:]
        for controller in WindowController.allControllers {
            let window = controller.window?.title ?? "Window"
            for (surfaceID, tabs) in controller.rootPane.tabPaths {
                map[surfaceID] = [window] + tabs.map(\.displayTitle)
            }
        }
        return map
    }

    /// Each live terminal pane's surface, keyed by the pane's root process — the one Deepscape
    /// started for it (its `login`), found by walking up from libghostty's foreground pid.
    static func surfaces(parents: [pid_t: pid_t]) -> [pid_t: UUID] {
        var map: [pid_t: UUID] = [:]
        for controller in WindowController.allControllers {
            for surfaceID in controller.rootPane.allSurfaceIDs {
                guard let foreground = SurfaceRegistry.shared.terminal(for: surfaceID)?.foregroundPID,
                      let root = root(of: foreground, parents: parents) else { continue }
                map[root] = surfaceID
            }
        }
        return map
    }

    /// The ancestor of `pid` (or `pid` itself) whose parent is the app — the process
    /// libghostty spawned for a pane. nil if `pid` doesn't descend from the app.
    static func root(of pid: pid_t, parents: [pid_t: pid_t]) -> pid_t? {
        let app = getpid()
        var current = pid
        while let parent = parents[current], parent > 1 {
            if parent == app { return current }
            current = parent
        }
        return nil
    }
}
