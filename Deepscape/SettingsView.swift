//
//  SettingsView.swift
//  Deepscape
//

import SwiftUI

struct SettingsView: View {
    @AppStorage("toolbarStyle") private var toolbarStyle = ToolbarStyle.large.rawValue
    @AppStorage("defaultWindowX") private var defaultWindowX = 25
    @AppStorage("defaultWindowY") private var defaultWindowY = 25
    @AppStorage("defaultWindowWidth") private var defaultWindowWidth = 50
    @AppStorage("defaultWindowHeight") private var defaultWindowHeight = 50

    var body: some View {
        Form {
            Section {
                Picker("Default toolbar style", selection: $toolbarStyle) {
                    ForEach(ToolbarStyle.allCases, id: \.rawValue) { style in
                        Text(style.rawValue.capitalized).tag(style.rawValue)
                    }
                }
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
