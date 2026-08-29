//
//  ContentView.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

struct ContentView: View {
    @ObservedObject var windowController: WindowController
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

    private var toolbarColorScheme: ColorScheme {
        AppSettings.shared.toolbarColorScheme(forSelectedTab: selectedTab)
    }

    private var contentColorScheme: ColorScheme {
        AppSettings.shared.contentColorScheme(forSelectedTab: selectedTab)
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

    private var isSplit: Bool {
        if case .split = windowController.rootPane { return true }
        return false
    }

    var body: some View {
        if isSplit {
            splitBody(windowController.rootPane)
        } else {
            normalBody
        }
    }

    /// Keep the shared TabViewStore in sync with the current tabs across all panes:
    /// prune surfaces for removed tabs, push config changes into existing ones, and
    /// drop find state for tabs that no longer exist. Used by both layouts.
    private func syncStore() {
        windowController.tabViewStore = tabViewStore
        tabViewStore.projectDir = projectDir
        tabViewStore.appOverrides = windowController.apps
        let ids = Set(windowController.allTabs.map(\.id))
        for id in findStates.keys where !ids.contains(id) {
            findStates[id] = nil
        }
        tabViewStore.removeAll(except: ids)
        for tab in windowController.allTabs {
            tabViewStore.updateView(for: tab, projectDir: projectDir)
        }
    }

    /// Store callbacks (search match info, tab notifications). Set once per layout.
    private func configureStoreCallbacks() {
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

    // MARK: - Split layout

    private func splitBody(_ root: PaneNode) -> some View {
        PaneTreeView(
            node: root,
            store: tabViewStore,
            projectDir: projectDir,
            windowController: windowController
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .top) {
            WindowDragStrip()
                .overlay(CursorArea(cursor: .openHand, contextMenu: windowController.menu))
                .frame(height: 10)
                .ignoresSafeArea(.container, edges: .top)
        }
        .background(AppSettings.shared.themeColor("colors.bg", for: toolbarColorScheme))
        .preferredColorScheme(toolbarColorScheme)
        .onAppear {
            configureStoreCallbacks()
            syncStore()
        }
        .onChange(of: windowController.rootPaneToken) { _, _ in syncStore() }
    }

    // MARK: - Normal (single tab group) layout

    private var normalBody: some View {
        ZStack(alignment: .topTrailing) {
            // Content is the root group rendered by the shared PaneView (its own tab
            // bar suppressed — the window renders it in the titlebar below).
            PaneView(
                group: windowController.rootGroup,
                store: tabViewStore,
                projectDir: projectDir,
                windowController: windowController,
                showTabBar: false
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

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
                    TabStripView(
                        tabs: windowController.tabs,
                        selectedTabID: windowController.selectedTabID,
                        toolbarStyle: windowController.toolbarStyle,
                        colorScheme: toolbarColorScheme,
                        isWindowFocused: windowController.isWindowFocused,
                        accentedIndex: windowController.accentedTabIndex,
                        onSelect: { index in
                            let id = windowController.tabs[index].id
                            DispatchQueue.main.async { windowController.selectedTabID = id }
                        },
                        onAddTab: { windowController.addTab(NSMenuItem()) },
                        onRightClick: { index, view, event in
                            windowController.showTabContextMenu(tabIndex: index, from: view, event: event)
                        },
                        onBackgroundRightClick: { view, event in
                            NSMenu.popUpContextMenu(windowController.menu, with: event, for: view)
                        }
                    )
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
            for tab in windowController.allTabs {
                tabViewStore.updateView(for: tab, projectDir: projectDir)
            }
        }
        .onChange(of: windowController.tabs) { _, _ in syncStore() }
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
            configureStoreCallbacks()
            syncStore()
        }
        .background(AppSettings.shared.themeColor("colors.bg", for: toolbarColorScheme))
        .animation(.easeInOut(duration: 0.25), value: toolbarColorScheme)
        .preferredColorScheme(toolbarColorScheme)
    }
}

#Preview {
    ContentView(windowController: WindowController())
}
