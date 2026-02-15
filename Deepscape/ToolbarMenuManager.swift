//
//  ToolbarMenuManager.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import Combine
import SwiftUI

class ToolbarMenuManager: NSObject, NSMenuDelegate, ObservableObject {
    private static let registry = NSHashTable<ToolbarMenuManager>.weakObjects()
    static var allManagers: [ToolbarMenuManager] { registry.allObjects }

    @Published var tabs: [Tab] = []
    @Published var selectedTabID: UUID?
    @Published var toolbarHidden = false
    var alwaysOnTop = false
    var compactToolbar = false
    var trafficLightsHidden = false
    var configPath: String?
    weak var window: NSWindow?
    private var eventMonitor: Any?
    private lazy var urlInputPanel = URLInputPanel()

    override init() {
        compactToolbar = UserDefaults.standard.bool(forKey: "compactToolbar")
        super.init()
        Self.registry.add(self)
        selectedTabID = tabs.first?.id
    }

    private static let blankIcon: NSImage = {
        let size = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)?.size ?? NSSize(width: 16, height: 16)
        return NSImage(size: size)
    }()

    private lazy var alwaysOnTopItem: NSMenuItem = {
        let item = NSMenuItem(title: "Always on top", action: #selector(toggleAlwaysOnTop(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "pin", accessibilityDescription: "Always on top")
        return item
    }()

    private lazy var compactToolbarItem: NSMenuItem = {
        let item = NSMenuItem(title: "Compact toolbar", action: #selector(toggleCompactToolbar(_:)), keyEquivalent: "")
        item.target = self
        item.image = Self.blankIcon
        return item
    }()

    private lazy var toolbarItem: NSMenuItem = {
        let item = NSMenuItem(title: "Hide toolbar", action: #selector(toggleToolbar(_:)), keyEquivalent: "")
        item.target = self
        item.image = Self.blankIcon
        return item
    }()

    private lazy var trafficLightsItem: NSMenuItem = {
        let item = NSMenuItem(title: "Hide traffic lights", action: #selector(toggleTrafficLights(_:)), keyEquivalent: "")
        item.target = self
        item.image = Self.blankIcon
        return item
    }()

    private lazy var editTabItem: NSMenuItem = {
        let item = NSMenuItem(title: "Edit current tab\u{2026}", action: #selector(editTab(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "character.textbox", accessibilityDescription: nil)
        return item
    }()

    private lazy var addTabItem: NSMenuItem = {
        let item = NSMenuItem(title: "Add tab\u{2026}", action: #selector(addTab(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        return item
    }()

    private lazy var removeTabItem: NSMenuItem = {
        let item = NSMenuItem(title: "Remove current tab", action: #selector(closeTab(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        return item
    }()

    lazy var menu: NSMenu = {
        let m = NSMenu()
        m.addItem(alwaysOnTopItem)
        m.addItem(compactToolbarItem)
        m.addItem(toolbarItem)
        m.addItem(trafficLightsItem)
        m.addItem(NSMenuItem.separator())
        m.addItem(editTabItem)
        m.addItem(NSMenuItem.separator())
        m.addItem(addTabItem)
        m.addItem(removeTabItem)
        m.delegate = self
        return m
    }()

    @objc func toggleAlwaysOnTop(_ sender: NSMenuItem) {
        alwaysOnTop.toggle()
        window?.level = alwaysOnTop ? .floating : .normal
    }

    @objc func toggleCompactToolbar(_ sender: NSMenuItem) {
        compactToolbar.toggle()
        window?.toolbarStyle = compactToolbar ? .unifiedCompact : .unified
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
            window.toolbar?.isVisible = true
            window.titlebarAppearsTransparent = false
            window.styleMask.remove(.fullSizeContentView)
        }
        debugLog("toggleToolbar: setFrame \(NSStringFromRect(frame))")
        window.setFrame(frame, display: true)
    }

    @objc func toggleTrafficLights(_ sender: NSMenuItem) {
        guard let window else { return }
        trafficLightsHidden.toggle()
        for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(buttonType)?.isHidden = trafficLightsHidden
        }
    }

    @objc func closeTab(_ sender: NSMenuItem) {
        guard let index = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }
        tabs.remove(at: index)
        if tabs.isEmpty {
            selectedTabID = nil
        } else {
            selectedTabID = tabs[min(index, tabs.count - 1)].id
        }
    }

    @objc func editTab(_ sender: NSMenuItem) {
        guard let window,
              let index = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }
        let tab = tabs[index]
        urlInputPanel.onSubmit = { [weak self] (url: URL, title: String) in
            guard let self else { return }
            self.tabs[index].title = title
            self.tabs[index].url = url
        }
        urlInputPanel.present(relativeTo: window, url: tab.url.absoluteString, title: tab.title)
    }

    @objc func addTab(_ sender: NSMenuItem) {
        guard let window else { return }
        urlInputPanel.onSubmit = { [weak self] (url: URL, title: String) in
            guard let self else { return }
            let tab = Tab(title: title, url: url)
            self.tabs.append(tab)
            self.selectedTabID = tab.id
        }
        urlInputPanel.present(relativeTo: window)
    }

    private static let tabMenuItemTag = 999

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
                item.state = tab.id == selectedTabID ? .on : .off
                item.image = Self.blankIcon
                menu.insertItem(item, at: 0)
            }
            let sep = NSMenuItem.separator()
            sep.tag = Self.tabMenuItemTag
            menu.insertItem(sep, at: tabs.count)
        }

        // Update static items
        alwaysOnTopItem.state = alwaysOnTop ? .on : .off
        compactToolbarItem.state = compactToolbar ? .on : .off
        toolbarItem.title = toolbarHidden ? "Show toolbar" : "Hide toolbar"
        trafficLightsItem.title = trafficLightsHidden ? "Show traffic lights" : "Hide traffic lights"
        let hasTab = selectedTabID != nil
        editTabItem.isEnabled = hasTab
        removeTabItem.isEnabled = hasTab
    }

    func install(on window: NSWindow) {
        guard self.window == nil else { return }
        self.window = window
        if compactToolbar {
            window.toolbarStyle = .unifiedCompact
        }

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            let contentRect = window.contentLayoutRect
            if event.locationInWindow.y > contentRect.maxY {
                let point = window.contentView!.convert(event.locationInWindow, from: nil)
                self.menu.popUp(positioning: nil, at: point, in: window.contentView!)
                return nil
            }
            return event
        }
    }

    func apply(_ config: WindowConfig) {
        if let tabConfigs = config.tabs {
            let currentURL = tabs.first(where: { $0.id == selectedTabID })?.url
            let newTabs = tabConfigs.map { Tab(title: $0.title, url: $0.url, injectScripts: $0.injectScripts ?? []) }
            let newSelectedID: UUID?
            if let currentURL, let match = newTabs.first(where: { $0.url == currentURL }) {
                newSelectedID = match.id
            } else {
                newSelectedID = newTabs.first?.id
            }
            DispatchQueue.main.async {
                self.tabs = newTabs
                self.selectedTabID = newSelectedID
            }
        }
        if let value = config.alwaysOnTop {
            alwaysOnTop = value
            window?.level = value ? .floating : .normal
        }
        if let value = config.compactToolbar {
            compactToolbar = value
            window?.toolbarStyle = value ? .unifiedCompact : .unified
        }
        if let value = config.toolbarHidden, value != toolbarHidden {
            toggleToolbar(NSMenuItem())
        }
        if let value = config.trafficLightsHidden {
            trafficLightsHidden = value
            for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                window?.standardWindowButton(buttonType)?.isHidden = value
            }
        }
        if let frame = config.window, let window {
            let current = window.frame
            let screenRect = window.screen?.frame ?? NSScreen.main?.frame ?? current
            let screenW = screenRect.width
            let screenH = screenRect.height
            let w = frame.width?.resolve(relativeTo: screenW) ?? current.size.width
            let h = frame.height?.resolve(relativeTo: screenH) ?? current.size.height
            let x = frame.x?.resolve(relativeTo: screenW) ?? current.origin.x
            let y = frame.y.map { screenH - $0.resolve(relativeTo: screenH) - h } ?? current.origin.y
            let newFrame = NSRect(x: x, y: y, width: w, height: h)
            debugLog("apply: setFrame \(NSStringFromRect(newFrame))")
            window.setFrame(newFrame, display: true)
        }
    }

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}
