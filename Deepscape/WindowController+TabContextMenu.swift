//
//  WindowController+TabContextMenu.swift
//  Deepscape
//

import AppKit

extension WindowController {
    func reloadTab(id tabID: UUID) {
        guard tabs.contains(where: { $0.id == tabID }) else { return }
        selectedTabID = tabID
        reloadToken = UUID()
    }

    func editTab(id tabID: UUID) {
        guard let window,
              let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let tab = tabs[index]
        guard let tabURL = tab.url else { return }
        selectedTabID = tabID
        urlInputPanel.onSubmit = { [weak self] (url: URL, title: String) in
            guard let self,
                  let i = self.tabs.firstIndex(where: { $0.id == tabID }) else { return }
            self.tabs[i].title = title
            self.tabs[i].url = url
        }
        urlInputPanel.present(relativeTo: window, url: tabURL.absoluteString, title: tab.title)
    }

    func closeTab(id tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let wasSelected = tabID == selectedTabID
        tabs.remove(at: index)
        if tabs.isEmpty {
            window?.close()
        } else if wasSelected {
            selectedTabID = tabs[max(index - 1, 0)].id
        }
    }

    /// Builds a menu with Reload, Edit, Style, and Close items for the given tab.
    func buildTabMenu(for tab: Tab) -> NSMenu {
        let menu = NSMenu()

        let reloadItem = NSMenuItem(title: "Reload", action: #selector(tabContextReload(_:)), keyEquivalent: "")
        reloadItem.target = self
        reloadItem.representedObject = tab.id
        reloadItem.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        menu.addItem(reloadItem)

        let editItem = NSMenuItem(title: "Edit\u{2026}", action: #selector(tabContextEdit(_:)), keyEquivalent: "")
        editItem.target = self
        editItem.representedObject = tab.id
        editItem.image = NSImage(systemSymbolName: "character.textbox", accessibilityDescription: nil)
        menu.addItem(editItem)

        let styleItem = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
        styleItem.image = NSImage(systemSymbolName: "sun.righthalf.filled", accessibilityDescription: nil)
        let styleSub = NSMenu()
        for (title, value) in [("Inherit", "inherit"), ("Light", "light"), ("Dark", "dark")] {
            let mi = NSMenuItem(title: title, action: #selector(tabContextSetStyle(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = ["tabID": tab.id, "value": value] as [String: Any]
            mi.state = {
                if value == "inherit" { return tab.styleOverride == nil ? .on : .off }
                return tab.styleOverride == value ? .on : .off
            }()
            styleSub.addItem(mi)
        }
        styleItem.submenu = styleSub
        menu.addItem(styleItem)

        let closeItem = NSMenuItem(title: "Close", action: #selector(tabContextClose(_:)), keyEquivalent: "")
        closeItem.target = self
        closeItem.representedObject = tab.id
        closeItem.image = NSImage(systemSymbolName: "xmark.rectangle", accessibilityDescription: nil)
        menu.addItem(closeItem)

        return menu
    }

    func showTabContextMenu(tabIndex: Int, from view: NSView, event: NSEvent) {
        guard tabIndex >= 0, tabIndex < tabs.count else { return }
        let tab = tabs[tabIndex]

        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: tab.title))
        menu.addItem(.separator())
        for item in buildTabMenu(for: tab).items {
            menu.addItem(item.copy() as! NSMenuItem)
        }

        accentedTabIndex = tabIndex
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        accentedTabIndex = nil
    }

    @objc private func tabContextReload(_ sender: NSMenuItem) {
        guard let tabID = sender.representedObject as? UUID else { return }
        reloadTab(id: tabID)
    }

    @objc private func tabContextEdit(_ sender: NSMenuItem) {
        guard let tabID = sender.representedObject as? UUID else { return }
        editTab(id: tabID)
    }

    @objc private func tabContextSetStyle(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: Any],
              let tabID = info["tabID"] as? UUID,
              let value = info["value"] as? String,
              let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs[index].styleOverride = value == "inherit" ? nil : value
    }

    @objc private func tabContextClose(_ sender: NSMenuItem) {
        guard let tabID = sender.representedObject as? UUID else { return }
        closeTab(id: tabID)
    }
}
