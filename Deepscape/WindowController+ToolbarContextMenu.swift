//
//  WindowController+ToolbarContextMenu.swift
//  Deepscape
//

import AppKit

extension WindowController {
    private static let blankIcon: NSImage = {
        let size = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)?.size ?? NSSize(width: 16, height: 16)
        return NSImage(size: size)
    }()

    private static let tabMenuItemTag = 999

    private var alwaysOnTopItem: NSMenuItem {
        if let item = toolbarMenuItems["alwaysOnTop"] { return item }
        let item = NSMenuItem(title: "Always on top", action: #selector(toggleAlwaysOnTop(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "pin", accessibilityDescription: "Always on top")
        toolbarMenuItems["alwaysOnTop"] = item
        return item
    }

    private var styleItem: NSMenuItem {
        if let item = toolbarMenuItems["style"] { return item }
        let item = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "sun.righthalf.filled", accessibilityDescription: "Style")
        toolbarMenuItems["style"] = item
        return item
    }

    /// The window-level Style submenu (Inherit / Light / Dark), rebuilt each time the
    /// menu opens so its checkmark tracks the current `styleOverride`.
    private func buildWindowStyleMenu() -> NSMenu {
        let sub = NSMenu()
        for (title, value) in [("Inherit", "inherit"), ("Light", "light"), ("Dark", "dark")] {
            let mi = NSMenuItem(title: title, action: #selector(setWindowStyle(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = value
            mi.state = {
                if value == "inherit" { return styleOverride == nil ? .on : .off }
                return styleOverride == value ? .on : .off
            }()
            sub.addItem(mi)
        }
        return sub
    }

    private var personalizeItem: NSMenuItem {
        if let item = toolbarMenuItems["personalize"] { return item }
        let item = NSMenuItem(title: "Personalize…", action: #selector(editPersonalization(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "paintbrush.fill", accessibilityDescription: "Personalize")
        toolbarMenuItems["personalize"] = item
        return item
    }

    private var windowLayoutItem: NSMenuItem {
        if let item = toolbarMenuItems["layout"] { return item }
        let item = makeWindowLayoutItem()
        toolbarMenuItems["layout"] = item
        return item
    }

    private var currentPaneItem: NSMenuItem {
        if let item = toolbarMenuItems["currentPane"] { return item }
        let item = NSMenuItem(title: "Current group", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: nil)
        toolbarMenuItems["currentPane"] = item
        return item
    }

    /// The "Current split" carrier; its submenu, and whether it shows, are set as the menu opens.
    private var currentSplitItem: NSMenuItem {
        if let item = toolbarMenuItems["currentSplit"] { return item }
        let item = makeCurrentSplitItem()
        toolbarMenuItems["currentSplit"] = item
        return item
    }

    private var currentTabItem: NSMenuItem {
        if let item = toolbarMenuItems["currentTab"] { return item }
        let item = NSMenuItem(title: "Current tab", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "capsule", accessibilityDescription: nil)
        toolbarMenuItems["currentTab"] = item
        return item
    }

    private var trafficLightsItem: NSMenuItem {
        if let item = toolbarMenuItems["trafficLights"] { return item }
        let item = NSMenuItem(title: "Hide traffic lights", action: #selector(toggleTrafficLights(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "circle.grid.2x1.left.filled", accessibilityDescription: nil)
        toolbarMenuItems["trafficLights"] = item
        return item
    }

    func buildToolbarMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(alwaysOnTopItem)
        m.addItem(trafficLightsItem)
        m.addItem(styleItem)
        m.addItem(personalizeItem)
        m.addItem(windowLayoutItem)
        m.addItem(NSMenuItem.separator())
        m.addItem(currentSplitItem)
        m.addItem(currentPaneItem)
        m.addItem(currentTabItem)
        m.delegate = self
        return m
    }

    @objc func toggleAlwaysOnTop(_ sender: NSMenuItem) {
        alwaysOnTop.toggle()
        window?.level = alwaysOnTop ? .floating : .normal
    }

    @objc func toggleTrafficLights(_ sender: NSMenuItem) {
        // Setting the property flips the buttons and reflows top-of-window controls.
        trafficLightsHidden.toggle()
    }

    @objc func setWindowStyle(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        styleOverride = value == "inherit" ? nil : value
    }

    @objc func editPersonalization(_ sender: NSMenuItem) {
        guard let window else { return }
        personalizationDialog.onChange = { [weak self] personalization in
            self?.personalization = personalization
        }
        personalizationDialog.present(relativeTo: window, personalization: personalization,
                                      projectDir: initialDir, appOverrides: apps)
    }

    @objc func selectTab(_ sender: NSMenuItem) {
        let index = sender.representedObject as! Int
        selectedTabID = tabs[index].id
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Remove previous dynamic tab items
        menu.items.filter { $0.tag == Self.tabMenuItemTag }.forEach { menu.removeItem($0) }

        // Tab list at the top when the (non-split) window toolbar is hidden, so tabs are
        // still reachable when the tab bar isn't shown. In a split window each pane's own
        // menu carries its tab list instead.
        let split: Bool = { if case .split = rootPane { return true }; return false }()
        if !split && activeGroup.toolbarHidden && !tabs.isEmpty {
            for (i, tab) in tabs.enumerated().reversed() {
                let item = NSMenuItem(title: tab.title, action: #selector(selectTab(_:)), keyEquivalent: "")
                item.target = self
                item.tag = Self.tabMenuItemTag
                item.representedObject = i
                let isSelected = tab.id == selectedTabID
                item.image = NSImage(systemSymbolName: isSelected ? "capsule.inset.filled" : "capsule", accessibilityDescription: nil)
                menu.insertItem(item, at: 0)
            }
            let sep = NSMenuItem.separator()
            sep.tag = Self.tabMenuItemTag
            menu.insertItem(sep, at: tabs.count)
        }

        // Window identity header at the very top (above any tab list). Rebuilt each open
        // via the dynamic-item tag so it tracks the live window title.
        let headerSep = NSMenuItem.separator()
        headerSep.tag = Self.tabMenuItemTag
        menu.insertItem(headerSep, at: 0)
        let windowHeader = NSMenuItem.sectionHeader(title: MenuIdentity.window(windowMenuLabel))
        windowHeader.tag = Self.tabMenuItemTag
        menu.insertItem(windowHeader, at: 0)

        // Update static items
        alwaysOnTopItem.state = alwaysOnTop ? .on : .off
        trafficLightsItem.title = trafficLightsHidden ? "Show traffic lights" : "Hide traffic lights"
        styleItem.submenu = buildWindowStyleMenu()

        // "Current split" submenu, only for a group that is a pane of a split.
        currentSplitItem.submenu = currentSplitMenu(for: activeGroup)
        currentSplitItem.isHidden = currentSplitItem.submenu == nil

        // "Current group" submenu — this group's new-tab / toolbar / split-close actions,
        // rebuilt each time so its checkmarks and Close-Group enablement are current.
        currentPaneItem.submenu = buildCurrentPaneMenu(for: activeGroup)

        // Rebuild "Current tab" submenu from the shared tab menu builder
        if let tab = tabs.first(where: { $0.id == selectedTabID }) {
            currentTabItem.isEnabled = true
            let sub = NSMenu()
            sub.addIdentityHeader(MenuIdentity.tab(tab))
            for item in buildTabMenu(for: tab).items {
                sub.addItem(item.copy() as! NSMenuItem)
            }
            currentTabItem.submenu = sub
        } else {
            currentTabItem.isEnabled = false
            currentTabItem.submenu = nil
        }

        // Preview split/close areas on hover in the freshly rebuilt submenus. The top
        // menu keeps this controller as its delegate (for this very update); recursion
        // only claims the submenus, whose delegate is otherwise nil.
        installMenuHoverHighlight(on: menu)
    }
}
