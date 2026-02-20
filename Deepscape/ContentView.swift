//
//  ContentView.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

struct ContentView: View {
    @ObservedObject var menuManager: ToolbarMenuManager
    @State private var navigationError: (url: String, message: String)?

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

    private var projectDir: String? {
        guard let configPath = menuManager.configPath else { return nil }
        let configDir = (configPath as NSString).deletingLastPathComponent
        return (configDir as NSString).deletingLastPathComponent
    }

    var body: some View {
        ZStack {
            if let tab = selectedTab {
                switch tab.app {
                case .browser:
                    if let url = tab.url {
                        WebView(
                            url: url,
                            injectScripts: tab.injectScripts,
                            onNavigationError: { url, message in navigationError = (url, message) },
                            onNavigationSuccess: { navigationError = nil }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        PlaceholderPanel {
                            PlaceholderMessage(
                                systemImage: "globe",
                                text: "No URL configured"
                            )
                        }
                    }

                    if let error = navigationError {
                        PlaceholderPanel {
                            PlaceholderMessage(
                                systemImage: "exclamationmark.triangle",
                                text: error.message,
                                detail: error.url
                            )
                        }
                    }

                case .libghostty:
                    GhosttyTerminalView(
                        workingDirectory: projectDir,
                        command: tab.command
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                        style: menuManager.toolbarStyle,
                        items: menuManager.tabs.isEmpty
                            ? [.init(content: .image(systemName: "plus"))]
                            : menuManager.tabs.map { .init(content: .text($0.title)) },
                        selectedIndex: menuManager.tabs.firstIndex { $0.id == menuManager.selectedTabID },
                        highlightColor: AppSettings.shared.highlightActiveTab.boolValue && menuManager.isWindowFocused
                            ? AppSettings.shared.highlightColor.colorValue
                            : nil,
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
        .onChange(of: menuManager.selectedTabID) { _, _ in
            navigationError = nil
        }
        .preferredColorScheme(.dark)
    }
}

#Preview {
    ContentView(menuManager: ToolbarMenuManager())
}
