//
//  SettingsView.swift
//  Deepscape
//

import SwiftUI

struct SettingsView: View {
    var body: some View {
        Form {
            ForEach(AppSettings.shared.groups) { group in
                Section(group.name) {
                    ForEach(group.settings) { setting in
                        settingRow(setting)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Deepscape Settings")
        .frame(width: 380)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func settingRow(_ setting: Setting) -> some View {
        switch setting.control {
        case .toggle:
            Toggle(setting.name, isOn: setting.boolBinding)
                .help(setting.description)

        case .integer(_, let unit):
            LabeledContent(setting.name) {
                HStack {
                    TextField("", value: setting.intBinding, format: .number)
                        .frame(width: 60)
                        .multilineTextAlignment(.trailing)
                    Text(unit)
                }
            }
            .help(setting.description)

        case .picker(_, let options):
            Picker(setting.name, selection: setting.stringBinding) {
                ForEach(options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            }
            .help(setting.description)
        }
    }
}

#Preview {
    SettingsView()
}
