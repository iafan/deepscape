//
//  WindowController+LayoutMenu.swift
//  Deepscape
//
//  The Layout submenu of a tab's and a window's context menu: saving that tab's or window's layout
//  to a file or the clipboard (see `LayoutIO`). Opening a layout makes something new, so it's
//  elsewhere: on a New Tab (`NewTabHostView`) and in the app's Layout menu.
//

import AppKit

extension WindowController {
    /// A tab's Layout submenu. `info` is the tab item's represented object.
    func tabLayoutItem(_ info: [String: Any]) -> NSMenuItem {
        layoutItem(export: #selector(exportTabLayoutFromMenu(_:)), copy: #selector(copyTabLayoutFromMenu(_:)),
                   representedObject: info)
    }

    /// The window's Layout submenu.
    func makeWindowLayoutItem() -> NSMenuItem {
        layoutItem(export: #selector(exportWindowLayoutFromMenu(_:)), copy: #selector(copyWindowLayoutFromMenu(_:)),
                   representedObject: nil)
    }

    private func layoutItem(export: Selector, copy: Selector, representedObject: Any?) -> NSMenuItem {
        let item = NSMenuItem(title: "Layout", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: nil)
        let sub = NSMenu()
        for (title, action) in [("Export\u{2026}", export), ("Copy", copy)] {
            let subItem = NSMenuItem(title: title, action: action, keyEquivalent: "")
            subItem.target = self
            subItem.representedObject = representedObject
            sub.addItem(subItem)
        }
        item.submenu = sub
        return item
    }

    @objc private func exportTabLayoutFromMenu(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        exportTabLayout(id: id, in: group)
    }

    @objc private func copyTabLayoutFromMenu(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        copyTabLayout(id: id, in: group)
    }

    @objc private func exportWindowLayoutFromMenu(_ sender: NSMenuItem) { exportWindowLayout() }

    @objc private func copyWindowLayoutFromMenu(_ sender: NSMenuItem) { copyWindowLayout() }
}
