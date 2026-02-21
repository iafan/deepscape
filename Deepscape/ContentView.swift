//
//  ContentView.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

struct ContentView: View {
    @ObservedObject var menuManager: ToolbarMenuManager
    @ObservedObject private var eventBus = EventBus.shared
    @State private var navigationError: (url: String, message: String)?
    @State private var tabViewStore = TabViewStore()

    private var selectedTab: Tab? {
        menuManager.tabs.first { $0.id == menuManager.selectedTabID }
    }

    private var toolbarHeight: CGFloat {
        switch menuManager.toolbarStyle {
        case .large: 52
        case .compact: 38
        case .tiny: 30
        }
    }

    private var highlightedTabs: Set<Int> {
        Set(menuManager.tabs.enumerated().compactMap { i, tab in
            eventBus.has(sourceTabID: tab.id, type: "notification") ? i : nil
        })
    }

    private var projectDir: String? {
        guard let configPath = menuManager.configPath else { return nil }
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

                if selectedTab?.app == .browser, let error = navigationError {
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
        .padding(.top, menuManager.toolbarHidden ? 0 : toolbarHeight)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .top) {
            if menuManager.toolbarHidden {
                WindowDragStrip(showGrabCursor: true)
                    .frame(height: 10)
                    .ignoresSafeArea(.container, edges: .top)
            } else {
                ZStack {
                    WindowDragStrip()
                    TabBar(
                        style: menuManager.toolbarStyle.tabBarStyle,
                        items: menuManager.tabs.isEmpty
                            ? [.init(content: .image(systemName: "plus"))]
                            : menuManager.tabs.map { .init(content: .text($0.title)) },
                        selectedIndex: menuManager.tabs.firstIndex { $0.id == menuManager.selectedTabID },
                        highlightColor: AppSettings.shared.highlightActiveTab.boolValue && menuManager.isWindowFocused
                            ? AppSettings.shared.highlightColor.colorValue
                            : nil,
                        highlightedTabs: highlightedTabs,
                        onSelect: { index in
                            if menuManager.tabs.isEmpty {
                                menuManager.addTab(NSMenuItem())
                            } else {
                                let id = menuManager.tabs[index].id
                                DispatchQueue.main.async { menuManager.selectedTabID = id }
                            }
                        }
                    )
                    .opacity(AppSettings.shared.dimInactiveWindowTabs.boolValue && !menuManager.isWindowFocused ? 0.5 : 1)
                }
                .frame(height: toolbarHeight)
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .onChange(of: menuManager.selectedTabID) { _, newID in
            navigationError = nil
            if let newID {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    EventBus.shared.clear(sourceTabID: newID, type: "notification")
                }
            }
        }
        .onChange(of: menuManager.isWindowFocused) { _, focused in
            if focused, let id = menuManager.selectedTabID {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    EventBus.shared.clear(sourceTabID: id, type: "notification")
                }
            }
        }
        .onChange(of: menuManager.tabs) { _, newTabs in
            tabViewStore.removeAll(except: Set(newTabs.map(\.id)))
            for tab in newTabs {
                tabViewStore.updateView(for: tab, projectDir: projectDir)
            }
        }
        .onAppear {
            tabViewStore.onNavigationError = { url, message in navigationError = (url, message) }
            tabViewStore.onNavigationSuccess = { navigationError = nil }
            tabViewStore.onTabNotification = { [weak menuManager] tabID, title, body, transient in
                if transient, menuManager?.selectedTabID == tabID, menuManager?.isWindowFocused == true {
                    debugLog("ContentView: suppressed notification from tab \(tabID) — title: \(title), body: \(body) (tab is active and window is focused)")
                    return
                }
                EventBus.shared.post(
                    type: "notification",
                    sourceTabID: tabID,
                    configPath: menuManager?.configPath,
                    payload: ["title": title, "body": body]
                )
            }
        }
        .preferredColorScheme(.dark)
    }
}

#Preview {
    ContentView(menuManager: ToolbarMenuManager())
}
