//
//  SettingsView.swift
//  Deepscape
//

import SwiftUI

struct SettingsView: View {
    @AppStorage("compactToolbar") private var compactToolbar = false

    var body: some View {
        TabView {
            Form {
                Toggle("Compact toolbar by default", isOn: $compactToolbar)
            }
            .padding()
            .tabItem {
                Label("General", systemImage: "slider.vertical.3")
            }
        }
        .frame(width: 300)
        .preferredColorScheme(.dark)
    }
}
