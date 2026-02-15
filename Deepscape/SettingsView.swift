//
//  SettingsView.swift
//  Deepscape
//

import SwiftUI

struct SettingsView: View {
    @AppStorage("compactToolbar") private var compactToolbar = false
    @AppStorage("defaultWindowX") private var defaultWindowX = 25
    @AppStorage("defaultWindowY") private var defaultWindowY = 25
    @AppStorage("defaultWindowWidth") private var defaultWindowWidth = 50
    @AppStorage("defaultWindowHeight") private var defaultWindowHeight = 50

    var body: some View {
        Form {
            Section {
                Toggle("Compact toolbar by default", isOn: $compactToolbar)
            }

            Section("Default window geometry") {
                percentField("X", value: $defaultWindowX)
                percentField("Y", value: $defaultWindowY)
                percentField("Width", value: $defaultWindowWidth)
                percentField("Height", value: $defaultWindowHeight)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Deepscape Settings")
        .frame(width: 380)
        .preferredColorScheme(.dark)
    }

    private func percentField(_ label: String, value: Binding<Int>) -> some View {
        LabeledContent(label) {
            HStack {
                TextField("", value: value, format: .number)
                    .frame(width: 60)
                    .multilineTextAlignment(.trailing)
                Text("%")
            }
        }
    }
}

#Preview {
    SettingsView()
}
