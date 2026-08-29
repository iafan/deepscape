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
    @State private var mouseFocusMonitor: Any?
    @State private var dragStripHovered = false

    private struct FindState {
        var visible = false
        var query = ""
        var matchInfo: String?
        var focusToken = UUID()
    }

    private var selectedTab: Tab? {
        windowController.tabs.first { $0.id == windowController.selectedTabID }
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

    var body: some View {
        windowContent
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
            .onChange(of: windowController.rootPaneToken) { _, _ in syncStore() }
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
            .onAppear {
                installMonitors()
                configureStoreCallbacks()
                syncStore()
            }
            .onDisappear { removeMonitors() }
    }


    // MARK: - Event monitors

    private func installMonitors() {
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak windowController] event in
            guard event.keyCode == 53,
                  let wc = windowController,
                  wc.isFindBarVisible,
                  event.window === wc.window else { return event }
            wc.findCommand = FindCommand(kind: .dismiss)
            return nil
        }
        // Focus-follows-click: clicking anywhere in a pane makes it the active pane,
        // so panes behave like independent windows. `locationInWindow` and each
        // pane's `frameInWindow` share the window's base coordinate system.
        mouseFocusMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak windowController] event in
            guard let wc = windowController, event.window === wc.window else { return event }
            let point = event.locationInWindow
            if let group = wc.rootPane.allGroups.first(where: { $0.frameInWindow.contains(point) }),
               group.id != wc.activeGroupID {
                wc.activeGroupID = group.id
            }
            return event
        }
    }

    private func removeMonitors() {
        for monitor in [escapeMonitor, mouseFocusMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
        }
        escapeMonitor = nil
        mouseFocusMonitor = nil
    }

    @ViewBuilder private var findBarOverlay: some View {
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

    // MARK: - Window content

    /// The whole window content is a pane tree: a non-split window is just a tree with a
    /// single `.group`, rendered by the same `PaneView` (in-content tab bar) as any split
    /// pane. One render path — no separate single-window layout.
    private var windowContent: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                PaneTreeView(
                    node: windowController.rootPane,
                    store: tabViewStore,
                    projectDir: projectDir,
                    windowController: windowController
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    WindowDragStrip()
                        .overlay(CursorArea(contextMenu: windowController.menu))
                        .overlay(alignment: .top) {
                            Rectangle()
                                .fill(
                                    dragStripHovered
                                        ? AppSettings.shared.themeColor("colors.selectionBg")
                                        : Color.clear
                                )
                                .frame(height: 4)
                                .allowsHitTesting(false)
                        }
                        .frame(height: 10)
                        .onHover { dragStripHovered = $0 }
                }

                // Anchor the find bar to the active pane's top-right corner.
                findBarOverlay
                    .padding(.top, activePaneInset(in: geo.size).top)
                    .padding(.trailing, activePaneInset(in: geo.size).trailing)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(AppSettings.shared.themeColor("colors.bg", for: toolbarColorScheme))
        .preferredColorScheme(toolbarColorScheme)
    }

    /// Top/trailing insets that place a top-trailing overlay at the active pane's
    /// top-right corner. `frameInWindow` is window base coords (y-up); the content
    /// fills the window, so `size` matches. Falls back to the window corner.
    private func activePaneInset(in size: CGSize) -> (top: CGFloat, trailing: CGFloat) {
        let f = windowController.activeGroup.frameInWindow
        guard f != .zero, size != .zero else { return (8, 8) }
        return (max(size.height - f.maxY, 0) + 8, max(size.width - f.maxX, 0) + 8)
    }

}

#Preview {
    ContentView(windowController: WindowController())
}
