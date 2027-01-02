//
//  TabDragging.swift
//  Deepscape
//
//  Coordinates drag-and-drop of tabs between (and within) tab strips. The drag
//  interaction lives in `DraggableTabBar`'s AppKit overlay (`TabDragArea`); this file owns
//  the shared pasteboard type and the model-level hand-off that reuses the existing
//  live-surface move machinery (`moveTab` / `detachTab`), so a dragged tab keeps its
//  surface alive exactly like the menu-driven moves do.
//

import AppKit

/// App-level coordinator for an in-flight tab drag. A tab is identified across every
/// window by its stable `Tab.id`; the source window/group are resolved on drop, so the
/// drag payload is just the id string on the pasteboard (see `TabDragPasteboard`, in
/// `DraggableTabBar`).
enum TabDragSession {
    /// Find the window/group currently holding `tabID`, scanning every window's whole pane
    /// tree (not just visible leaves — a dragged tab may live in an unselected pane).
    static func locate(_ tabID: UUID) -> (controller: WindowController, group: TabGroup)? {
        for controller in WindowController.allControllers {
            for group in controller.rootPane.allGroups where group.tabs.contains(where: { $0.id == tabID }) {
                return (controller, group)
            }
        }
        return nil
    }

    /// Whether `tabID` can be dropped into `destGroup`: any tab but one that holds the group, or that
    /// has claims, itself or inside it, when a tab around the group does too (see `TabClaims`).
    static func canDrop(tabID: UUID, into destGroup: TabGroup) -> Bool {
        guard let (_, sourceGroup) = locate(tabID),
              let tab = sourceGroup.tabs.first(where: { $0.id == tabID }) else { return false }
        guard !tab.contains(destGroup) else { return false }
        return !tab.subtreeTabs.contains { !$0.claims.isEmpty } || !isInsideClaimingTab(destGroup)
    }

    private static func isInsideClaimingTab(_ group: TabGroup) -> Bool {
        WindowController.allControllers.contains { $0.rootPane.claimingTab(around: group) != nil }
    }

    /// Drop `tabID` into `destGroup` at `index` (a same-group drop reorders; a cross-group
    /// drop moves the live surface). Runs the same referenced-before-removed ordering as the
    /// menu move, so the global-union GC never sees the surface unreferenced.
    static func drop(tabID: UUID, into destGroup: TabGroup, at index: Int?, in destination: WindowController) {
        guard let (source, sourceGroup) = locate(tabID) else { return }
        source.moveTab(id: tabID, in: sourceGroup, toGroup: destGroup, in: destination, at: index)
    }

    /// Detach `tabID` into its own new window — the "dragged out into empty space" gesture.
    /// `frame` (screen coords) is the detach-preview frame the drag was showing, so the new
    /// window opens exactly where the preview sat; `nil` falls back to the default placement.
    /// A no-op when the tab is already its window's only tab (nothing to detach into).
    static func detach(tabID: UUID, frame: CGRect? = nil) {
        guard let (source, sourceGroup) = locate(tabID) else { return }
        source.detachTab(id: tabID, in: sourceGroup, frame: frame)
    }
}
