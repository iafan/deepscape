//
//  ContentView.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

struct ContentView: View {
    @ObservedObject var menuManager: ToolbarMenuManager

    private static let blankURL = Bundle.main.url(forResource: "blank", withExtension: "html")!

    var body: some View {
        WebView(
            url: menuManager.tabs.first { $0.id == menuManager.selectedTabID }?.url ?? Self.blankURL,
            injectScripts: menuManager.tabs.first { $0.id == menuManager.selectedTabID }?.injectScripts ?? []
        )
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
        .toolbar(removing: .title)
        .toolbar {
            if !menuManager.toolbarHidden {
                ToolbarItem(placement: .principal) {
                    if menuManager.tabs.isEmpty {
                        Button(action: { menuManager.addTab(NSMenuItem()) }) {
                            Image(systemName: "plus")
                                .frame(minWidth: 40)
                        }
                        .buttonStyle(.borderless)
                    } else {
                        // Defer the binding write to the next run loop iteration.
                        // A direct $menuManager.selectedTabID binding causes the Picker
                        // to publish @Published changes during SwiftUI's view update,
                        // triggering "Publishing changes from within view updates is not
                        // allowed, this will cause undefined behavior."
                        Picker("Tab", selection: Binding(
                            get: { menuManager.selectedTabID },
                            set: { newValue in
                                DispatchQueue.main.async { menuManager.selectedTabID = newValue }
                            }
                        )) {
                            ForEach(menuManager.tabs) { tab in
                                Text(tab.title).tag(Optional(tab.id))
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
        }
    }
}

#Preview {
    ContentView(menuManager: ToolbarMenuManager())
}
