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

    private var toolbarHeight: CGFloat {
        switch menuManager.toolbarStyle {
        case .large: 52
        case .compact: 38
        case .tiny: 30
        }
    }

    var body: some View {
        WebView(
            url: menuManager.tabs.first { $0.id == menuManager.selectedTabID }?.url ?? Self.blankURL,
            injectScripts: menuManager.tabs.first { $0.id == menuManager.selectedTabID }?.injectScripts ?? []
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                        onSelect: { index in
                            if menuManager.tabs.isEmpty {
                                menuManager.addTab(NSMenuItem())
                            } else {
                                let id = menuManager.tabs[index].id
                                DispatchQueue.main.async { menuManager.selectedTabID = id }
                            }
                        }
                    )
                }
                .frame(height: toolbarHeight)
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .preferredColorScheme(.dark)
    }
}

#Preview {
    ContentView(menuManager: ToolbarMenuManager())
}
