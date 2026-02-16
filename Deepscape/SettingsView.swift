//
//  SettingsView.swift
//  Deepscape
//

import SwiftUI

struct SettingsView: View {
    @State private var activePopover: String?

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
            Toggle(isOn: setting.boolBinding) {
                settingLabel(setting)
            }

        case .integer(_, let unit):
            LabeledContent {
                HStack {
                    TextField("", value: setting.intBinding, format: .number)
                        .frame(width: 60)
                        .multilineTextAlignment(.trailing)
                    Text(unit)
                }
            } label: {
                settingLabel(setting)
            }

        case .picker(_, let options):
            Picker(selection: setting.stringBinding) {
                ForEach(options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            } label: {
                settingLabel(setting)
            }
        }
    }

    private func settingLabel(_ setting: Setting) -> some View {
        let isPresented = Binding<Bool>(
            get: { activePopover == setting.id },
            set: { activePopover = $0 ? setting.id : nil }
        )
        return HStack(spacing: 4) {
            Text(setting.name)
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary.opacity(0.5))
                .font(.caption)
                .onTapGesture { activePopover = activePopover == setting.id ? nil : setting.id }
                .popover(isPresented: isPresented, arrowEdge: .trailing) {
                    Text(setting.description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(width: 200, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
        }
    }
}

#Preview {
    SettingsView()
}
