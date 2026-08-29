//
//  WindowController+PaneTabMenu.swift
//  Deepscape
//
//  Group-scoped versions of the tab context menu and tab operations, so a tab
//  bar inside a split pane behaves identically to the window's own tab bar.
//  The window's legacy path uses `WindowController+TabContextMenu`; these mirror
//  it but act on a specific `TabGroup` rather than `self.tabs`.
//

import AppKit

extension WindowController {

    // MARK: - Operations

    func addTab(to group: TabGroup) {
        let tab = Tab(title: "New Tab", app: .new)
        group.tabs.append(tab)
        group.selectedTabID = tab.id
    }

    func reloadTab(id tabID: UUID, in group: TabGroup) {
        guard let tab = group.tabs.first(where: { $0.id == tabID }) else { return }
        group.selectedTabID = tabID
        tabViewStore?.reloadView(for: tab, projectDir: projectDir)
    }

    func editTab(id tabID: UUID, in group: TabGroup) {
        guard let window,
              let index = group.tabs.firstIndex(where: { $0.id == tabID }),
              let tabURL = group.tabs[index].url else { return }
        let tab = group.tabs[index]
        group.selectedTabID = tabID
        urlInputPanel.onSubmit = { [weak group] (url: URL, title: String) in
            guard let group,
                  let i = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
            group.tabs[i].title = title
            group.tabs[i].url = url
        }
        urlInputPanel.present(relativeTo: window, url: tabURL.absoluteString, title: tab.title)
    }

    func closeTab(id tabID: UUID, in group: TabGroup) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let wasSelected = tabID == group.selectedTabID
        tabViewStore?.removeView(for: tabID)
        group.tabs.remove(at: index)
        if wasSelected {
            group.selectedTabID = group.tabs.isEmpty ? nil : group.tabs[max(index - 1, 0)].id
        }
    }

    // MARK: - Menus

    /// Builds Reload / Edit / Style / Close for a tab in a specific pane group.
    func buildPaneTabMenu(for tab: Tab, in group: TabGroup) -> NSMenu {
        let menu = NSMenu()
        func info(_ extra: [String: Any] = [:]) -> [String: Any] {
            var d: [String: Any] = ["tabID": tab.id, "group": group]
            d.merge(extra) { _, new in new }
            return d
        }

        let reloadItem = NSMenuItem(title: "Reload", action: #selector(paneContextReload(_:)), keyEquivalent: "")
        reloadItem.target = self
        reloadItem.representedObject = info()
        reloadItem.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        menu.addItem(reloadItem)

        let editItem = NSMenuItem(title: "Edit\u{2026}", action: #selector(paneContextEdit(_:)), keyEquivalent: "")
        editItem.target = self
        editItem.representedObject = info()
        editItem.image = NSImage(systemSymbolName: "character.textbox", accessibilityDescription: nil)
        menu.addItem(editItem)

        let styleItem = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
        styleItem.image = NSImage(systemSymbolName: "sun.righthalf.filled", accessibilityDescription: nil)
        let styleSub = NSMenu()
        for (title, value) in [("Inherit", "inherit"), ("Light", "light"), ("Dark", "dark")] {
            let mi = NSMenuItem(title: title, action: #selector(paneContextSetStyle(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = info(["value": value])
            mi.state = {
                if value == "inherit" { return tab.styleOverride == nil ? .on : .off }
                return tab.styleOverride == value ? .on : .off
            }()
            styleSub.addItem(mi)
        }
        styleItem.submenu = styleSub
        menu.addItem(styleItem)

        let closeItem = NSMenuItem(title: "Close", action: #selector(paneContextClose(_:)), keyEquivalent: "")
        closeItem.target = self
        closeItem.representedObject = info()
        closeItem.image = NSImage(systemSymbolName: "xmark.rectangle", accessibilityDescription: nil)
        menu.addItem(closeItem)

        return menu
    }

    func showPaneTabContextMenu(group: TabGroup, tabIndex: Int, from view: NSView, event: NSEvent) {
        guard tabIndex >= 0, tabIndex < group.tabs.count else { return }
        let tab = group.tabs[tabIndex]

        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: tab.title))
        menu.addItem(.separator())
        for item in buildPaneTabMenu(for: tab, in: group).items {
            menu.addItem(item.copy() as! NSMenuItem)
        }

        group.accentedIndex = tabIndex
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        group.accentedIndex = nil
    }

    /// Background (non-tab) right-click on a pane's tab bar: add a tab, split the
    /// pane, or close it.
    func showPaneBackgroundMenu(group: TabGroup, from view: NSView, event: NSEvent) {
        let menu = NSMenu()
        let addItem = NSMenuItem(title: "New Tab", action: #selector(paneContextAddTab(_:)), keyEquivalent: "t")
        addItem.keyEquivalentModifierMask = .command
        addItem.target = self
        addItem.representedObject = ["group": group]
        addItem.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        menu.addItem(addItem)
        menu.addItem(.separator())
        for item in paneLayoutMenuItems(for: group) { menu.addItem(item) }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    /// Split Horizontally / Split Vertically / Close Pane, targeting `group`.
    func paneLayoutMenuItems(for group: TabGroup) -> [NSMenuItem] {
        let splitH = NSMenuItem(title: "Split Horizontally", action: #selector(paneContextSplitHorizontal(_:)), keyEquivalent: "")
        splitH.target = self
        splitH.representedObject = ["group": group]
        splitH.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: nil)

        let splitV = NSMenuItem(title: "Split Vertically", action: #selector(paneContextSplitVertical(_:)), keyEquivalent: "")
        splitV.target = self
        splitV.representedObject = ["group": group]
        splitV.image = NSImage(systemSymbolName: "rectangle.split.1x2", accessibilityDescription: nil)

        let close = NSMenuItem(title: "Close Pane", action: #selector(paneContextClosePane(_:)), keyEquivalent: "")
        close.target = self
        close.representedObject = ["group": group]
        close.image = NSImage(systemSymbolName: "xmark.square", accessibilityDescription: nil)
        close.isEnabled = rootPane.allGroups.count > 1

        return [splitH, splitV, close]
    }

    @objc private func paneContextSplitHorizontal(_ sender: NSMenuItem) {
        guard let group = group(from: sender) else { return }
        splitPane(group, orientation: .horizontal)
    }

    @objc private func paneContextSplitVertical(_ sender: NSMenuItem) {
        guard let group = group(from: sender) else { return }
        splitPane(group, orientation: .vertical)
    }

    @objc private func paneContextClosePane(_ sender: NSMenuItem) {
        guard let group = group(from: sender) else { return }
        closePane(group)
    }

    // MARK: - Handlers

    private func group(from sender: NSMenuItem) -> TabGroup? {
        (sender.representedObject as? [String: Any])?["group"] as? TabGroup
    }

    private func tabID(from sender: NSMenuItem) -> UUID? {
        (sender.representedObject as? [String: Any])?["tabID"] as? UUID
    }

    @objc private func paneContextReload(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        reloadTab(id: id, in: group)
    }

    @objc private func paneContextEdit(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        editTab(id: id, in: group)
    }

    @objc private func paneContextSetStyle(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: Any],
              let group = info["group"] as? TabGroup,
              let id = info["tabID"] as? UUID,
              let value = info["value"] as? String,
              let index = group.tabs.firstIndex(where: { $0.id == id }) else { return }
        group.tabs[index].styleOverride = value == "inherit" ? nil : value
    }

    @objc private func paneContextClose(_ sender: NSMenuItem) {
        guard let group = group(from: sender), let id = tabID(from: sender) else { return }
        closeTab(id: id, in: group)
    }

    @objc private func paneContextAddTab(_ sender: NSMenuItem) {
        guard let group = group(from: sender) else { return }
        addTab(to: group)
    }
}
