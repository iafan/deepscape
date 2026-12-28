//
//  WindowController+MenuHoverHighlight.swift
//  Deepscape
//
//  Highlights the region a context-menu item refers to as the user hovers it. When
//  a menu item that carries a "previewArea" is highlighted, `NSMenuDelegate`'s
//  `menu(_:willHighlightItem:)` fires and we draw a border overlay — the same look
//  as the leader-key pane highlight — around the affected area:
//
//    • a tab's "Split" item        → the tab's CONTENT area (pane minus its tab strip), or
//                                     the WHOLE pane when its group splits (`splitDividesGroup`)
//    • a pane's "Split" / "Close"   → the WHOLE pane (tab strip + content)
//    • a "Move to" target           → the destination group (in whatever window it lives)
//    • a split menu's item          → the split, or the two panes it swaps
//
//  The area an item wants is carried in its `representedObject` under "previewArea"
//  ("content" or "pane"). The group to outline is "group" by default, or "destGroup"
//  (with "destController" naming its window) for a cross-window "Move to" target.
//  A split menu's item carries a `SplitMenuAction` instead, which knows its own area
//  (see `highlight(for:)`). Any other item clears the highlight when hovered.
//

import AppKit

/// Menu delegate that highlights the area a menu item refers to on hover. A dedicated
/// object (not the WindowController itself) so it never collides with the controller's
/// own `menuNeedsUpdate` handling on the toolbar menu.
final class MenuHoverHighlightDelegate: NSObject, NSMenuDelegate {
    private weak var controller: WindowController?
    // Above the window but below the open menu (which sits at popUpMenu level). No fade:
    // hover flips between items rapidly, so the highlight must track instantly.
    private let overlay = PaneHighlightOverlay(
        level: NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1))

    init(controller: WindowController) {
        self.controller = controller
    }

    // MARK: - NSMenuDelegate

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        if let action = item?.representedObject as? SplitMenuAction {
            if let controller, let window = controller.window,
               let highlight = controller.highlight(for: action) {
                overlay.show(screenFrame: window.convertToScreen(highlight.frameInWindow),
                             windowFrame: window.frame, mode: highlight.mode)
            } else {
                overlay.hide()
            }
            return
        }
        guard let info = item?.representedObject as? [String: Any],
              let area = info["previewArea"] as? String else {
            overlay.hide()
            return
        }
        // A "Move to" target highlights the destination group in its own window
        // (which may be a different window); every other item highlights a group
        // in this controller's window.
        let group = (info["destGroup"] as? TabGroup) ?? (info["group"] as? TabGroup)
        let window = (info["destController"] as? WindowController)?.window ?? controller?.window
        guard let group, let window else {
            overlay.hide()
            return
        }
        let region: PaneHighlightOverlay.Region = area == "content" ? .content : .pane
        let mode = (info["highlightMode"] as? String).flatMap(PaneHighlightMode.init)
        overlay.show(group: group, region: region, mode: mode, in: window)
    }

    func menuDidClose(_ menu: NSMenu) {
        overlay.hide()
    }
}

extension WindowController {
    /// Sets the menu-hover-highlight delegate on `menu` and all its submenus, without
    /// clobbering a menu that already has a delegate (e.g. the toolbar menu, which
    /// relies on the controller's own `menuNeedsUpdate`). Call at menu-open time,
    /// after any submenus have been built.
    func installMenuHoverHighlight(on menu: NSMenu) {
        if menu.delegate == nil {
            menu.delegate = menuHoverHighlightDelegate
        }
        for item in menu.items {
            if let submenu = item.submenu {
                installMenuHoverHighlight(on: submenu)
            }
        }
    }
}
