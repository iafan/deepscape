//
//  LayoutHistory.swift
//  Deepscape
//
//  In-memory undo/redo of *layout structure* across the whole app — tab moves/reorders,
//  split & close, tab renames, and window open/close/detach. Deliberately NOT a content
//  history: a snapshot freezes each window's tree shape and identities but not a browser's
//  URL or a terminal's cwd, and restore rebinds each leaf to the surface's *current* value
//  so undo never navigates or reloads a live view.
//
//  Snapshots reuse the live tree types (PaneNode / TabGroup / SplitNode / Tab / Surface)
//  rather than a parallel serialization: `capture` deep-clones the live tree into fresh
//  (frozen) instances, and `AppLayoutHistory` installs a fresh clone of a stored snapshot on
//  restore so the stored one stays pristine for repeated undo/redo. Windows are matched
//  across undo/redo by a stable `WindowController.windowID`, so a closed window is recreated
//  and a detached tab moves back.
//

import AppKit

/// A frozen structural copy of one window: its cloned pane tree plus the window-level state
/// restore needs to recreate or reconfigure the window. `activeGroupID`/`rootGroupID` are the
/// cloned ids of the window's active pane and stable `rootGroup`.
struct WindowLayoutSnapshot {
    var windowID: UUID
    var root: PaneNode
    var activeGroupID: UUID
    var rootGroupID: UUID

    // Window-level attributes (mirrors what `WindowController.apply` consumes), so a closed
    // window comes back configured, not just structured.
    var title: String?
    var initialDir: String?
    var frame: NSRect?
    var placements: [WindowPlacement]
    var alwaysOnTop: Bool
    var focusable: Bool
    var trafficLightsHidden: Bool
    var styleOverride: String?
    var personalization: Personalization?
    var apps: [String: AppOverride]?
    /// Read only when the window is recreated: a privacy window must not come back a regular one.
    var profileKind: ProfileKind

    /// A structural fingerprint of the tree: node types, split orientations + child counts,
    /// a surface's id + kind (so changing a blank chooser into a browser/terminal counts),
    /// and each group's ordered tab (id + user-chosen title) list and tab-bar chrome — an
    /// auto-managed title is excluded so browser navigation doesn't record undo states.
    /// Excludes selection,
    /// split ratios, toolbar width, window frame, and every surface *content* field (url/cwd) —
    /// so only genuinely undoable edits (moves, reorders, split/close, rename, type change)
    /// change it.
    static func treeSignature(of node: PaneNode) -> String {
        switch node {
        case .surface(let surface):
            return "s(\(surface.id.uuidString):\(kindKey(surface.app)))"
        case .split(let split):
            let kids = split.children.map { treeSignature(of: $0) }.joined(separator: ",")
            return "sp:\(split.orientation.rawValue)[\(kids)]"
        case .group(let group):
            let tabs = group.tabs
                // Include the title only when user-chosen: an auto-managed title (a browser
                // tab relabeling itself as its page title changes) must not push undo states.
                .map { "\($0.id.uuidString)=\($0.autoTitle ? "" : $0.title)~\(treeSignature(of: $0.pane))" }
                .joined(separator: ",")
            return "g:\(group.toolbarHidden ? 1 : 0):\(group.toolbarStyle.rawValue):\(group.toolbarPosition.rawValue){\(tabs)}"
        }
    }

    /// Stable string for a surface's app kind — a chooser (`new`) becoming a browser/terminal
    /// is a layout change worth recording.
    private static func kindKey(_ app: TabApp) -> String {
        switch app {
        case .new: return "new"
        case .browser: return "browser"
        case .terminal: return "terminal"
        case .plugin(let name): return "plugin:\(name)"
        case .detachedPlaceholder: return "detached-placeholder"
        }
    }
}

/// A frozen structural copy of the whole app: every persistable window, front-to-back, plus
/// which window was key so focus can be restored.
struct AppLayoutSnapshot {
    var windows: [WindowLayoutSnapshot]
    var keyWindowID: UUID?
}

/// Deep-clone a live pane tree into fresh, frozen instances. `Tab`/`Surface` are value types
/// (copied automatically, ids preserved); `TabGroup`/`SplitNode` are classes mutated in place,
/// so they must be re-instantiated or the "snapshot" would track future edits. Cloned groups
/// get fresh ids, so the source ids of the active/root groups are translated to their clones'.
enum LayoutClone {
    static func clone(_ node: PaneNode,
                      activeSourceID: UUID,
                      rootSourceID: UUID,
                      activeCloneID: inout UUID?,
                      rootCloneID: inout UUID?) -> PaneNode {
        switch node {
        case .surface(let surface):
            return .surface(surface)
        case .split(let split):
            let children = split.children.map {
                clone($0, activeSourceID: activeSourceID, rootSourceID: rootSourceID,
                      activeCloneID: &activeCloneID, rootCloneID: &rootCloneID)
            }
            return .split(SplitNode(orientation: split.orientation, children: children, ratios: split.ratios))
        case .group(let group):
            let tabs = group.tabs.map { tab -> Tab in
                var copy = tab
                copy.pane = clone(tab.pane, activeSourceID: activeSourceID, rootSourceID: rootSourceID,
                                  activeCloneID: &activeCloneID, rootCloneID: &rootCloneID)
                return copy
            }
            let cloned = TabGroup(
                tabs: tabs,
                selectedTabID: group.selectedTabID,
                toolbarHidden: group.toolbarHidden,
                toolbarStyle: group.toolbarStyle,
                toolbarPosition: group.toolbarPosition,
                toolbarWidth: group.toolbarWidth
            )
            if group.id == activeSourceID { activeCloneID = cloned.id }
            if group.id == rootSourceID { rootCloneID = cloned.id }
            return .group(cloned)
        }
    }
}

/// A bounded undo/redo pair of snapshot stacks. `record` pushes onto undo and clears redo
/// (standard branch truncation); `undo`/`redo` pop one side and push the supplied current
/// state onto the other.
struct LayoutHistoryStack<Snapshot> {
    private(set) var undoStack: [Snapshot] = []
    private(set) var redoStack: [Snapshot] = []
    private let limit = 100

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    mutating func record(_ snapshot: Snapshot) {
        undoStack.append(snapshot)
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack.removeAll()
    }

    mutating func undo(current: Snapshot) -> Snapshot? {
        guard let target = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return target
    }

    mutating func redo(current: Snapshot) -> Snapshot? {
        guard let target = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return target
    }

    mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
