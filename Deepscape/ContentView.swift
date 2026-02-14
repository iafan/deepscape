//
//  ContentView.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

struct ContentView: View {
    @StateObject private var menuManager = ToolbarMenuManager()

    private static let blankURL = Bundle.main.url(forResource: "blank", withExtension: "html")!

    var body: some View {
        WebView(url: menuManager.tabs.first { $0.id == menuManager.selectedTabID }?.url ?? Self.blankURL)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: menuManager.toolbarHidden ? .top : [])
        .overlay(alignment: .top) {
            if menuManager.toolbarHidden {
                WindowDragStrip()
                    .frame(height: 10)
                    .ignoresSafeArea(.container, edges: .top)
            }
        }
        .preferredColorScheme(.dark)
        .background(WindowAccessor(menuManager: menuManager))
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if menuManager.tabs.isEmpty {
                    Button(action: { menuManager.addTab(NSMenuItem()) }) {
                        Image(systemName: "plus")
                            .frame(minWidth: 40)
                    }
                    .buttonStyle(.borderless)
                } else {
                    Picker("Tab", selection: $menuManager.selectedTabID) {
                        ForEach(menuManager.tabs) { tab in
                            Text(tab.title).tag(Optional(tab.id))
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .configureCurrentWindow)) { _ in
            let isKey = menuManager.window?.isKeyWindow ?? true
            NSLog("[Deepscape] configureCurrentWindow received, isKeyWindow=%@, pendingConfig=%@",
                  isKey ? "true" : "false",
                  AppDelegate.shared.pendingConfig != nil ? "set" : "nil")
            guard isKey else { return }
            let path = AppDelegate.shared.pendingConfigPath
            guard let config = AppDelegate.shared.claimPendingConfig() else { return }
            NSLog("[Deepscape] Applying config (%d tabs)", config.tabs?.count ?? 0)
            menuManager.configPath = path
            menuManager.apply(config)
        }
    }
}

#Preview {
    ContentView()
}
