//
//  WindowController+LayoutMenu.swift
//  Deepscape
//
//  The Layout submenu of a tab's and a window's context menu: saving that tab's or window's layout
//  to a file or the clipboard (see `LayoutIO`), or a tab's for other projects (`ReusableLayout`). Opening a layout makes something new, so it's
//  elsewhere: on a New Tab (`NewTabHostView`) and in the app's Layout menu.
//

import AppKit

extension WindowController {
    /// A tab's Layout submenu. `info` is the tab item's represented object.
    func tabLayoutItem(for tab: Tab, in group: TabGroup, _ info: [String: Any]) -> NSMenuItem {
        let item = layoutItem([("Export\u{2026}", #selector(exportTabLayoutFromMenu(_:))),
                               ("Copy", #selector(copyTabLayoutFromMenu(_:))),
                               ("Save as Reusable\u{2026}", #selector(saveReusableLayoutFromMenu(_:)))],
                              representedObject: info)
        item.submenu?.addItem(syncItem(for: tab, in: group, info))
        return item
    }

    /// The Sync with File submenu: which file the tab is kept in and whether it's up to date,
    /// which shows the file in Finder, then choosing a file and letting go of it.
    private func syncItem(for tab: Tab, in group: TabGroup, _ info: [String: Any]) -> NSMenuItem {
        let item = NSMenuItem(title: "Sync with File", action: nil, keyEquivalent: "")
        let file = tab.claims.syncFile
        if file == nil, let obstacle = syncObstacle(for: tab, in: group) {
            item.isEnabled = false
            item.toolTip = obstacle
        }
        let sub = NSMenu()
        sub.autoenablesItems = false
        let status = NSMenuItem(title: syncStatus(of: file), action: #selector(showSyncFileFromMenu(_:)),
                                keyEquivalent: "")
        status.target = self
        status.representedObject = info
        status.isEnabled = file != nil
        status.toolTip = file
        sub.addItem(status)
        sub.addItem(.separator())
        for (title, action) in [("Choose File\u{2026}", #selector(chooseSyncFileFromMenu(_:))),
                                ("Unlink from File", #selector(unlinkSyncFileFromMenu(_:)))] {
            let subItem = NSMenuItem(title: title, action: action, keyEquivalent: "")
            subItem.target = self
            subItem.representedObject = info
            sub.addItem(subItem)
        }
        sub.items.last?.isEnabled = file != nil
        item.submenu = sub
        return item
    }

    private func syncStatus(of file: String?) -> String {
        guard let file else { return "Not synced" }
        let name = (file as NSString).lastPathComponent
        return switch LayoutSync.shared.problems[file] {
        case nil: "Synced with \(name)"
        case .unwritable: "Can\u{2019}t save to \(name)"
        case .changedOutside: "Paused: \(name) was changed outside Deepscape"
        }
    }

    /// The window's Layout submenu.
    func makeWindowLayoutItem() -> NSMenuItem {
        layoutItem([("Export\u{2026}", #selector(exportWindowLayoutFromMenu(_:))),
                    ("Copy", #selector(copyWindowLayoutFromMenu(_:)))],
                   representedObject: nil)
    }

    private func layoutItem(_ commands: [(title: String, action: Selector)], representedObject: Any?) -> NSMenuItem {
        let item = NSMenuItem(title: "Layout", action: nil, keyEquivalent: "")
        item.image = LayoutGlyph.menuImage()
        let sub = NSMenu()
        // Each item's own `isEnabled` counts.
        sub.autoenablesItems = false
        for (title, action) in commands {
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

    @objc private func saveReusableLayoutFromMenu(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        saveReusableLayout(id: id, in: group)
    }

    @objc private func showSyncFileFromMenu(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender),
              let file = group.tabs.first(where: { $0.id == id })?.claims.syncFile else { return }
        if FileManager.default.fileExists(atPath: file) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)])
        } else {
            // Finder can't select a file that's gone; its folder is the next best.
            NSWorkspace.shared.open(URL(fileURLWithPath: file).deletingLastPathComponent())
        }
    }

    @objc private func chooseSyncFileFromMenu(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        syncTab(id: id, in: group)
    }

    @objc private func unlinkSyncFileFromMenu(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        LayoutSync.shared.turnOff(tabID: id, in: group)
    }

    @objc private func exportWindowLayoutFromMenu(_ sender: NSMenuItem) { exportWindowLayout() }

    @objc private func copyWindowLayoutFromMenu(_ sender: NSMenuItem) { copyWindowLayout() }
}
