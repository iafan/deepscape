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

    private var toolbarStyleItem: NSMenuItem {
        if let item = toolbarMenuItems["toolbarStyle"] { return item }
        let item = NSMenuItem(title: "Toolbar size", action: nil, keyEquivalent: "")
        item.image = Self.blankIcon
        let sub = NSMenu()
        for style in ToolbarStyle.allCases {
            let mi = NSMenuItem(title: style.rawValue.capitalized, action: #selector(setToolbarStyle(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = style.rawValue
            sub.addItem(mi)
        }
        item.submenu = sub
        toolbarMenuItems["toolbarStyle"] = item
        return item
    }

    private var currentTabItem: NSMenuItem {
        if let item = toolbarMenuItems["currentTab"] { return item }
        let item = NSMenuItem(title: "Current tab", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "capsule", accessibilityDescription: nil)
        toolbarMenuItems["currentTab"] = item
        return item
    }

    private var toolbarItem: NSMenuItem {
        if let item = toolbarMenuItems["toolbar"] { return item }
        let item = NSMenuItem(title: "Hide toolbar", action: #selector(toggleToolbar(_:)), keyEquivalent: "")
        item.target = self
        item.image = Self.blankIcon
        toolbarMenuItems["toolbar"] = item
        return item
    }

    private var trafficLightsItem: NSMenuItem {
        if let item = toolbarMenuItems["trafficLights"] { return item }
        let item = NSMenuItem(title: "Hide traffic lights", action: #selector(toggleTrafficLights(_:)), keyEquivalent: "")
        item.target = self
        item.image = Self.blankIcon
        toolbarMenuItems["trafficLights"] = item
        return item
    }

    private var addTabItem: NSMenuItem {
        if let item = toolbarMenuItems["addTab"] { return item }
        let item = NSMenuItem(title: "New Tab", action: #selector(addTab(_:)), keyEquivalent: "t")
        item.keyEquivalentModifierMask = .command
        item.target = self
        item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        toolbarMenuItems["addTab"] = item
        return item
    }

    private var splitHorizontalItem: NSMenuItem {
        if let item = toolbarMenuItems["splitH"] { return item }
        let item = NSMenuItem(title: "Split Horizontally", action: #selector(toolbarSplitHorizontal(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: nil)
        toolbarMenuItems["splitH"] = item
        return item
    }

    private var splitVerticalItem: NSMenuItem {
        if let item = toolbarMenuItems["splitV"] { return item }
        let item = NSMenuItem(title: "Split Vertically", action: #selector(toolbarSplitVertical(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "rectangle.split.1x2", accessibilityDescription: nil)
        toolbarMenuItems["splitV"] = item
        return item
    }

    private var closePaneItem: NSMenuItem {
        if let item = toolbarMenuItems["closePane"] { return item }
        let item = NSMenuItem(title: "Close Pane", action: #selector(toolbarClosePane(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "xmark.square", accessibilityDescription: nil)
        toolbarMenuItems["closePane"] = item
        return item
    }

    func buildToolbarMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(alwaysOnTopItem)
        m.addItem(toolbarStyleItem)
        m.addItem(toolbarItem)
        m.addItem(trafficLightsItem)
        m.addItem(NSMenuItem.separator())
        m.addItem(currentTabItem)
        m.addItem(NSMenuItem.separator())
        m.addItem(splitHorizontalItem)
        m.addItem(splitVerticalItem)
        m.addItem(closePaneItem)
        m.addItem(NSMenuItem.separator())
        m.addItem(addTabItem)
        m.delegate = self
        return m
    }

    @objc func toolbarSplitHorizontal(_ sender: NSMenuItem) { splitActivePane(.horizontal) }
    @objc func toolbarSplitVertical(_ sender: NSMenuItem) { splitActivePane(.vertical) }
    @objc func toolbarClosePane(_ sender: NSMenuItem) { closeActivePane() }

    @objc func toggleAlwaysOnTop(_ sender: NSMenuItem) {
        alwaysOnTop.toggle()
        window?.level = alwaysOnTop ? .floating : .normal
    }

    @objc func setToolbarStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = ToolbarStyle(rawValue: raw) else { return }
        toolbarStyle = style
        applyToolbarStyle()
    }

    @objc func toggleToolbar(_ sender: NSMenuItem) {
        guard let window else { return }
        let frame = window.frame
        toolbarHidden.toggle()
        if toolbarHidden {
            window.toolbar?.isVisible = false
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
        } else {
            applyToolbarStyle()
        }
        debugLog("WindowController: toggleToolbar setFrame \(NSStringFromRect(frame))")
        window.setFrame(frame, display: true)

        // When traffic lights are coupled to toolbar, toggle them to match
        if !AppSettings.shared.controlTrafficLightsSeparately.boolValue && trafficLightsHidden != toolbarHidden {
            trafficLightsHidden = toolbarHidden
            for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(buttonType)?.isHidden = trafficLightsHidden
            }
        }
    }

    @objc func toggleTrafficLights(_ sender: NSMenuItem) {
        guard let window else { return }
        trafficLightsHidden.toggle()
        for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(buttonType)?.isHidden = trafficLightsHidden
        }
    }

    @objc func addTab(_ sender: NSMenuItem) {
        let tab = Tab(title: "New Tab", app: .new)
        tabs.append(tab)
        selectedTabID = tab.id
    }

    @objc func selectTab(_ sender: NSMenuItem) {
        let index = sender.representedObject as! Int
        selectedTabID = tabs[index].id
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Remove previous dynamic tab items
        menu.items.filter { $0.tag == Self.tabMenuItemTag }.forEach { menu.removeItem($0) }

        // Insert tab items at the top when toolbar is hidden
        if toolbarHidden && !tabs.isEmpty {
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

        // Update static items
        trafficLightsItem.isHidden = !AppSettings.shared.controlTrafficLightsSeparately.boolValue
        alwaysOnTopItem.state = alwaysOnTop ? .on : .off
        if let sub = toolbarStyleItem.submenu {
            for item in sub.items {
                item.state = (item.representedObject as? String) == toolbarStyle.rawValue ? .on : .off
            }
        }
        toolbarItem.title = toolbarHidden ? "Show toolbar" : "Hide toolbar"
        trafficLightsItem.title = trafficLightsHidden ? "Show traffic lights" : "Hide traffic lights"
        closePaneItem.isEnabled = rootPane.allGroups.count > 1

        // Rebuild "Current tab" submenu from the shared tab menu builder
        if let tab = tabs.first(where: { $0.id == selectedTabID }) {
            currentTabItem.isEnabled = true
            let sub = NSMenu()
            sub.addItem(.sectionHeader(title: tab.title))
            sub.addItem(.separator())
            for item in buildTabMenu(for: tab).items {
                sub.addItem(item.copy() as! NSMenuItem)
            }
            currentTabItem.submenu = sub
        } else {
            currentTabItem.isEnabled = false
            currentTabItem.submenu = nil
        }
    }
}
