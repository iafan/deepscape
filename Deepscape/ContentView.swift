//
//  ContentView.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

struct ContentView: View {
    @ObservedObject var windowController: WindowController
    @ObservedObject private var eventBus = EventBus.shared
    @State private var tabViewStore = TabViewStore()
    @State private var findStates: [UUID: FindState] = [:]
    @State private var escapeMonitor: Any?

    private struct FindState {
        var visible = false
        var query = ""
        var matchInfo: String?
        var focusToken = UUID()
    }

    private var selectedTab: Tab? {
        windowController.tabs.first { $0.id == windowController.selectedTabID }
    }

    private var toolbarHeight: CGFloat {
        switch windowController.toolbarStyle {
        case .large: 52
        case .compact: 38
        case .tiny: 30
        }
    }

    private var highlightedTabs: Set<Int> {
        Set(windowController.tabs.enumerated().compactMap { i, tab in
            eventBus.has(sourceTabID: tab.id, type: "notification") ? i : nil
        })
    }

    private func isPlugin(_ app: TabApp) -> Bool {
        if case .plugin = app { return true }
        return false
    }

    private var toolbarColorScheme: ColorScheme {
        guard AppSettings.shared.adaptiveToolbarTheme.boolValue else {
            return AppSettings.shared.style.stringValue == "light" ? .light : .dark
        }
        // Per-tab style override (only when adaptive is on)
        if let tab = selectedTab, let override = tab.styleOverride {
            return override == "light" ? .light : .dark
        }
        if let tab = selectedTab, tab.app == .terminal {
            var variant = AppSettings.shared.terminalStyle.stringValue
            if variant == "inherit" { variant = AppSettings.shared.style.stringValue }
            return variant == "light" ? .light : .dark
        }
        return AppSettings.shared.style.stringValue == "light" ? .light : .dark
    }

    private var contentColorScheme: ColorScheme {
        if let tab = selectedTab, let override = tab.styleOverride {
            return override == "light" ? .light : .dark
        }
        return toolbarColorScheme
    }

    private var projectDir: String? {
        guard let configPath = windowController.configPath else { return nil }
        let configDir = (configPath as NSString).deletingLastPathComponent
        return (configDir as NSString).deletingLastPathComponent
    }

    private func showFind(for tab: Tab) {
        let tabID = tab.id
        if findStates[tabID] == nil {
            findStates[tabID] = FindState()
        }
        findStates[tabID]?.visible = true
        findStates[tabID]?.focusToken = UUID()
        windowController.isFindBarVisible = true
        tabViewStore.startSearch(for: tab)
        if let query = findStates[tabID]?.query, !query.isEmpty {
            tabViewStore.updateSearchQuery(for: tab, query: query)
        }
    }

    private func dismissFind(for tabID: UUID) {
        findStates[tabID]?.visible = false
        windowController.isFindBarVisible = false
        if let tab = windowController.tabs.first(where: { $0.id == tabID }) {
            tabViewStore.endSearch(for: tab)
            tabViewStore.focusView(for: tabID)
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if selectedTab != nil {
                TabContentContainerView(
                    store: tabViewStore,
                    selectedTab: selectedTab,
                    projectDir: projectDir,
                    style: contentColorScheme == .light ? "light" : "dark"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let tab = selectedTab, tab.app == .new {
                    StartPane(
                        bgColor: AppSettings.shared.themeColor("colors.bg", for: contentColorScheme),
                        fgColor: AppSettings.shared.themeColor("colors.fg", for: contentColorScheme),
                        onBrowser: {
                            if let index = windowController.tabs.firstIndex(where: { $0.id == tab.id }) {
                                windowController.tabs[index].app = .browser
                                windowController.tabs[index].title = "Browser"
                            }
                        },
                        onTerminal: {
                            if let index = windowController.tabs.firstIndex(where: { $0.id == tab.id }) {
                                windowController.tabs[index].app = .terminal
                                windowController.tabs[index].title = "Terminal"
                            }
                        }
                    )
                }
                else if let tab = selectedTab, tab.app == .browser, tab.url == nil {
                    BrowserStartPane(bgColor: AppSettings.shared.themeColor("colors.bg", for: contentColorScheme), fgColor: AppSettings.shared.themeColor("colors.fg", for: contentColorScheme)) { url, title in
                        if let index = windowController.tabs.firstIndex(where: { $0.id == tab.id }) {
                            windowController.tabs[index].url = url
                            windowController.tabs[index].title = title
                        }
                    }
                }
            } else {
                AppSettings.shared.themeColor("colors.bg", for: toolbarColorScheme)
            }

            if let tabID = selectedTab?.id, findStates[tabID]?.visible == true {
                FindBar(
                    query: Binding(
                        get: { findStates[tabID]?.query ?? "" },
                        set: { findStates[tabID]?.query = $0 }
                    ),
                    matchInfo: findStates[tabID]?.matchInfo,
                    reverseControls: selectedTab?.app == .terminal,
                    focusToken: findStates[tabID]?.focusToken,
                    onCommit: { backwards in
                        guard let tab = selectedTab else { return }
                        let query = findStates[tabID]?.query ?? ""
                        if backwards {
                            tabViewStore.findPrevious(for: tab, query: query)
                        } else {
                            tabViewStore.findNext(for: tab, query: query)
                        }
                    },
                    onDismiss: {
                        dismissFind(for: tabID)
                    }
                )
            }
        }
        .overlay(alignment: .top) {
            if !windowController.toolbarHidden && AppSettings.shared.showShadow.boolValue {
                VStack {
                    EllipticalGradient(
                        colors: [.black.opacity(0.2), .clear],
                        center: .init(x: 0.5, y: -0.5),
                        startRadiusFraction: 0,
                        endRadiusFraction: 1
                    )
                    .frame(height: 40)
                    Spacer()
                }
                .allowsHitTesting(false)
            }
        }
        .clipped()
        .padding(.top, windowController.toolbarHidden ? 0 : toolbarHeight)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .top) {
            if windowController.toolbarHidden {
                WindowDragStrip()
                    .overlay(CursorArea(cursor: .openHand, contextMenu: windowController.menu))
                    .frame(height: 10)
                    .ignoresSafeArea(.container, edges: .top)
            } else {
                ZStack {
                    WindowDragStrip()
                    TabBar(
                        style: windowController.toolbarStyle.tabBarStyle,
                        items: windowController.tabs.isEmpty
                            ? [.init(content: .image(systemName: "plus"))]
                            : windowController.tabs.map { .init(content: .text($0.title)) },
                        selectedIndex: windowController.tabs.firstIndex { $0.id == windowController.selectedTabID },
                        highlightBgColor: AppSettings.shared.highlightActiveTab.boolValue && windowController.isWindowFocused
                            ? AppSettings.shared.themeColor("colors.selectionBg", for: toolbarColorScheme)
                            : nil,
                        highlightFgColor: AppSettings.shared.highlightActiveTab.boolValue && windowController.isWindowFocused
                            ? AppSettings.shared.themeColor("colors.selectionFg", for: toolbarColorScheme)
                            : nil,
                        fgColor: AppSettings.shared.themeColor("colors.fg", for: toolbarColorScheme),
                        headingColor: AppSettings.shared.themeColor("colors.heading", for: toolbarColorScheme),
                        highlightedTabs: highlightedTabs,
                        onSelect: { index in
                            if windowController.tabs.isEmpty {
                                windowController.addTab(NSMenuItem())
                            } else {
                                let id = windowController.tabs[index].id
                                DispatchQueue.main.async { windowController.selectedTabID = id }
                            }
                        },
                        onRightClick: windowController.tabs.isEmpty ? nil : { index, view, event in
                            windowController.showTabContextMenu(tabIndex: index, from: view, event: event)
                        },
                        onBackgroundRightClick: { view, event in
                            NSMenu.popUpContextMenu(windowController.menu, with: event, for: view)
                        },
                        accentedIndex: windowController.accentedTabIndex
                    )
                    .opacity(AppSettings.shared.dimInactiveWindowTabs.boolValue && !windowController.isWindowFocused ? 0.5 : 1)
                }
                .frame(height: toolbarHeight)
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .onChange(of: windowController.selectedTabID) { _, newID in
            if let newID {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    EventBus.shared.clear(sourceTabID: newID, type: "notification")
                }
                windowController.isFindBarVisible = findStates[newID]?.visible == true
            } else {
                windowController.isFindBarVisible = false
            }
        }
        .onChange(of: windowController.isWindowFocused) { _, focused in
            if focused, let id = windowController.selectedTabID {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    EventBus.shared.clear(sourceTabID: id, type: "notification")
                }
            }
        }
        .onChange(of: windowController.reloadToken) { _, _ in
            if let tab = selectedTab {
                tabViewStore.reloadView(for: tab, projectDir: projectDir)
            }
        }
        .onChange(of: windowController.pluginReloadToken) { _, _ in
            for tab in windowController.tabs {
                tabViewStore.updateView(for: tab, projectDir: projectDir)
            }
        }
        .onChange(of: windowController.tabs) { _, newTabs in
            let validIDs = Set(newTabs.map(\.id))
            for id in findStates.keys where !validIDs.contains(id) {
                findStates[id] = nil
            }
            tabViewStore.projectDir = projectDir
            tabViewStore.appOverrides = windowController.apps
            tabViewStore.removeAll(except: validIDs)
            for tab in newTabs {
                tabViewStore.updateView(for: tab, projectDir: projectDir)
            }
        }
        .onChange(of: windowController.findCommand) { _, command in
            guard let command, let tab = selectedTab else { return }
            let tabID = tab.id
            switch command.kind {
            case .show:
                showFind(for: tab)
            case .next:
                let query = findStates[tabID]?.query ?? ""
                tabViewStore.findNext(for: tab, query: query)
            case .previous:
                let query = findStates[tabID]?.query ?? ""
                tabViewStore.findPrevious(for: tab, query: query)
            case .useSelection:
                tabViewStore.useSelectionForFind(for: tab) { text in
                    guard let text, !text.isEmpty else { return }
                    showFind(for: tab)
                    findStates[tabID]?.query = text
                    tabViewStore.updateSearchQuery(for: tab, query: text)
                }
            case .dismiss:
                dismissFind(for: tabID)
            }
        }
        .onChange(of: windowController.zoomCommand) { _, command in
            guard let command, let tab = selectedTab else { return }
            switch command.kind {
            case .zoomIn: tabViewStore.zoomIn(for: tab)
            case .zoomOut: tabViewStore.zoomOut(for: tab)
            case .reset: tabViewStore.resetZoom(for: tab)
            }
        }
        .onChange(of: findStates[selectedTab?.id ?? UUID()]?.query) { _, newQuery in
            guard let tab = selectedTab else { return }
            tabViewStore.updateSearchQuery(for: tab, query: newQuery ?? "")
        }
        .onDisappear {
            if let monitor = escapeMonitor {
                NSEvent.removeMonitor(monitor)
                escapeMonitor = nil
            }
        }
        .onAppear {
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak windowController] event in
                guard event.keyCode == 53,
                      let wc = windowController,
                      wc.isFindBarVisible,
                      event.window === wc.window else { return event }
                wc.findCommand = FindCommand(kind: .dismiss)
                return nil
            }
            tabViewStore.projectDir = projectDir
            tabViewStore.appOverrides = windowController.apps
            tabViewStore.onSearchMatchInfo = { tabID, info in findStates[tabID]?.matchInfo = info }
            tabViewStore.onTabNotification = { [weak windowController] tabID, title, body, transient in
                if transient, windowController?.selectedTabID == tabID, windowController?.isWindowFocused == true {
                    debugLog("ContentView: suppressed notification from tab \(tabID) — title: \(title), body: \(body) (tab is active and window is focused)")
                    return
                }
                EventBus.shared.post(
                    type: "notification",
                    sourceTabID: tabID,
                    configPath: windowController?.configPath,
                    payload: ["title": title, "body": body]
                )
            }
        }
        .background(AppSettings.shared.themeColor("colors.bg", for: toolbarColorScheme))
        .animation(.easeInOut(duration: 0.25), value: toolbarColorScheme)
        .preferredColorScheme(toolbarColorScheme)
    }
}

#Preview {
    ContentView(windowController: WindowController())
}
