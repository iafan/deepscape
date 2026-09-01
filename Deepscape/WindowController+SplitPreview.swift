//
//  WindowController+SplitPreview.swift
//  Deepscape
//
//  Previews the region a split/close context-menu item will affect. As the user
//  hovers such an item, `NSMenuDelegate.menu(_:willHighlightItem:)` fires and we
//  draw a border overlay — the same look as the leader-key pane highlight — around
//  the affected area:
//
//    • a tab's "Split" item  → the tab's CONTENT area (pane minus its tab strip)
//    • a pane's "Split" / "Close Pane" → the WHOLE pane (tab strip + content)
//
//  Which area an item wants is carried in its `representedObject` under the
//  "previewArea" key ("content" or "pane"); the group is under "group". Items
//  without a "previewArea" clear the preview when highlighted.
//

import AppKit
import SwiftUI

/// Menu delegate that highlights the area a split/close item will affect on hover.
/// A dedicated object (not the WindowController itself) so it never collides with the
/// controller's own `menuNeedsUpdate` handling on the toolbar menu.
final class SplitPreviewMenuDelegate: NSObject, NSMenuDelegate {
    private weak var controller: WindowController?
    private var panel: NSPanel?

    init(controller: WindowController) {
        self.controller = controller
    }

    // MARK: - NSMenuDelegate

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard let info = item?.representedObject as? [String: Any],
              let area = info["previewArea"] as? String,
              let group = info["group"] as? TabGroup,
              let window = controller?.window else {
            hide()
            return
        }
        let frameInWindow = area == "content" ? group.contentFrameInWindow : group.frameInWindow
        guard frameInWindow != .zero else {
            hide()
            return
        }
        let mode = (info["highlightMode"] as? String).flatMap(PaneHighlightMode.init)
        show(frameInWindow: frameInWindow, mode: mode, window: window)
    }

    func menuDidClose(_ menu: NSMenu) {
        hide()
    }

    // MARK: - Overlay

    private func show(frameInWindow: CGRect, mode: PaneHighlightMode?, window: NSWindow) {
        let frame = window.convertToScreen(frameInWindow)
        // Same corner geometry as keyboard-navigation highlights: corners touching the
        // window edge hug the window's radius, interior corners stay pane-rounded/square.
        let radii = PaneHighlightGeometry.cornerRadii(paneFrame: frame, windowFrame: window.frame)

        if panel == nil {
            let p = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            // Above the window but below the open menu, which sits at popUpMenu level.
            p.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .transient]
            p.hasShadow = false
            panel = p
        }
        // No fade: hover flips between items rapidly, so the highlight must track the
        // hovered item instantly. An async fade would let a stale hide/show land out of
        // order and leave the highlight inverted.
        let overlay = ZStack {
            PaneBorderView(radii: radii)
            if let mode { mode.overlay }
        }
        panel?.contentView = NSHostingView(rootView: overlay)
        panel?.setFrame(frame, display: true)
        panel?.alphaValue = 1
        panel?.orderFront(nil)
    }

    private func hide() {
        panel?.orderOut(nil)
    }
}

extension WindowController {
    /// Sets the split-preview delegate on `menu` and all its submenus, without
    /// clobbering a menu that already has a delegate (e.g. the toolbar menu, which
    /// relies on the controller's own `menuNeedsUpdate`). Call at menu-open time,
    /// after any submenus have been built.
    func installSplitPreviewDelegate(on menu: NSMenu) {
        if menu.delegate == nil {
            menu.delegate = splitPreviewDelegate
        }
        for item in menu.items {
            if let submenu = item.submenu {
                installSplitPreviewDelegate(on: submenu)
            }
        }
    }
}
