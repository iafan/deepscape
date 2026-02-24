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
    @State private var navigationErrors: [UUID: (url: String, message: String)] = [:]
    @State private var tabViewStore = TabViewStore()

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

    private var projectDir: String? {
        guard let configPath = windowController.configPath else { return nil }
        let configDir = (configPath as NSString).deletingLastPathComponent
        return (configDir as NSString).deletingLastPathComponent
    }

    var body: some View {
        ZStack {
            if selectedTab != nil {
                TabContentContainerView(
                    store: tabViewStore,
                    selectedTab: selectedTab,
                    projectDir: projectDir
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let app = selectedTab?.app, (app == .browser || isPlugin(app)),
                   let tabID = selectedTab?.id, let error = navigationErrors[tabID] {
                    PlaceholderPanel {
                        PlaceholderMessage(
                            systemImage: "exclamationmark.triangle",
                            text: error.message,
                            detail: error.url
                        )
                    }
                }

                if selectedTab?.app == .browser, selectedTab?.url == nil {
                    PlaceholderPanel {
                        PlaceholderMessage(
                            systemImage: "globe",
                            text: "No URL configured"
                        )
                    }
                }
            } else {
                PlaceholderPanel {
                    DeepscapeLogo()
                        .fill(.white.opacity(0.2), style: FillStyle(eoFill: true))
                        .frame(width: 40, height: 40)
                }
            }
        }
        .padding(.top, windowController.toolbarHidden ? 0 : toolbarHeight)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .top) {
            if windowController.toolbarHidden {
                WindowDragStrip(showGrabCursor: true)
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
                        highlightColor: AppSettings.shared.highlightActiveTab.boolValue && windowController.isWindowFocused
                            ? AppSettings.shared.highlightColor.colorValue
                            : nil,
                        highlightedTabs: highlightedTabs,
                        onSelect: { index in
                            if windowController.tabs.isEmpty {
                                windowController.addTab(NSMenuItem())
                            } else {
                                let id = windowController.tabs[index].id
                                DispatchQueue.main.async { windowController.selectedTabID = id }
                            }
                        }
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
            for id in navigationErrors.keys where !validIDs.contains(id) {
                navigationErrors[id] = nil
            }
            tabViewStore.projectDir = projectDir
            tabViewStore.appOverrides = windowController.apps
            tabViewStore.removeAll(except: validIDs)
            for tab in newTabs {
                tabViewStore.updateView(for: tab, projectDir: projectDir)
            }
        }
        .onAppear {
            tabViewStore.projectDir = projectDir
            tabViewStore.appOverrides = windowController.apps
            tabViewStore.onNavigationError = { tabID, url, message in navigationErrors[tabID] = (url, message) }
            tabViewStore.onNavigationSuccess = { tabID in navigationErrors[tabID] = nil }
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
        .preferredColorScheme(.dark)
    }
}

#Preview {
    ContentView(windowController: WindowController())
}
