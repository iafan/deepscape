//
//  AppPropertyFields.swift
//  Deepscape
//
//  The fields for a plugin app's declared `properties`, as the Edit dialog shows them: a
//  plugin tab's own args, and a surface background's (see `TabEditSheet`). A dumb view
//  over a values dictionary; the host injects `loadOptions` to ask the app for a dynamic
//  enum's choices, keeping this buildable in the DeepscapePreview target.
//

import SwiftUI

struct AppPropertyFields: View {
    let properties: [AppProperty]
    @Binding var values: [String: String]
    /// The choices for a dynamic enum (`AppProperty.hasDynamicOptions`), given the current
    /// values; nil when the app can't be asked.
    let loadOptions: (_ key: String, _ values: [String: String]) async -> [AppProperty.Option]?

    /// The loaded choices per dynamic enum key; refreshed whenever any value changes, so a
    /// choice list can follow another field (a pack's wallpapers follow the pack).
    @State private var dynamicOptions: [String: [AppProperty.Option]] = [:]

    var body: some View {
        ForEach(properties) { property in
            field(property)
        }
        .task(id: values) { await refreshOptions() }
    }

    /// Seed values for `properties` from existing args, falling back to each default.
    static func seed(_ properties: [AppProperty], from args: [String: String]) -> [String: String] {
        var seeded: [String: String] = [:]
        for property in properties {
            seeded[property.key] = args[property.key] ?? property.default ?? ""
        }
        return seeded
    }

    /// The args to store for `values`, or nil when a required field is blank (the dialog
    /// then stays open). Path values expand a leading ~ so a typed "~/notes.md" round-trips;
    /// empties are dropped so an unset optional arg doesn't reach the app as "".
    static func args(_ properties: [AppProperty], from values: [String: String]) -> [String: String]? {
        var args: [String: String] = [:]
        for property in properties {
            let raw = (values[property.key] ?? "").trimmingCharacters(in: .whitespaces)
            if property.required == true && raw.isEmpty { return nil }
            let value = property.type == .path && raw.hasPrefix("~")
                ? (raw as NSString).expandingTildeInPath : raw
            if !value.isEmpty { args[property.key] = value }
        }
        return args
    }

    private func refreshOptions() async {
        for property in properties where property.hasDynamicOptions {
            let options = await loadOptions(property.key, values) ?? []
            if Task.isCancelled { return }
            dynamicOptions[property.key] = options
        }
    }

    private func binding(for key: String) -> Binding<String> {
        Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
    }

    /// One editable field, chosen by the property's type.
    @ViewBuilder
    private func field(_ property: AppProperty) -> some View {
        switch property.type {
        case .bool:
            VStack(alignment: .leading, spacing: 4) {
                Toggle(property.displayLabel, isOn: Binding(
                    get: { values[property.key] == "true" },
                    set: { values[property.key] = $0 ? "true" : "false" }
                ))
                helpText(property)
            }

        case .enum:
            EditFieldRow(label: property.displayLabel + ":") {
                Picker("", selection: binding(for: property.key)) {
                    if property.hasDynamicOptions {
                        dynamicChoices(property)
                    } else {
                        ForEach(property.options ?? [], id: \.value) { option in
                            Text(option.label).tag(option.value)
                        }
                    }
                }
                .labelsHidden()
                helpText(property)
            }

        case .time:
            EditFieldRow(label: property.displayLabel + ":") {
                timeField(property)
                helpText(property)
            }

        case .string, .path, .number:
            EditFieldRow(label: property.displayLabel + ":") {
                TextField(property.placeholder ?? "", text: binding(for: property.key))
                helpText(property)
            }
        }
    }

    /// A dynamic enum's choices: "Default" (empty — the app picks), the app's list, and the
    /// current value when the app no longer offers it, so opening the dialog never silently
    /// changes a setting.
    @ViewBuilder
    private func dynamicChoices(_ property: AppProperty) -> some View {
        let options = dynamicOptions[property.key] ?? []
        let current = values[property.key] ?? ""
        Text("Default").tag("")
        ForEach(options, id: \.value) { option in
            Text(option.label).tag(option.value)
        }
        if !current.isEmpty, !options.contains(where: { $0.value == current }) {
            Text("\(current) (unavailable)").tag(current)
        }
    }

    /// A `time` field: a time-of-day picker storing "HH:MM". An unset value shows noon
    /// until it's picked.
    private func timeField(_ property: AppProperty) -> some View {
        HStack {
            TimeOfDayPicker(selection: Binding(
                get: { Self.parse(values[property.key] ?? "") ?? Self.noon },
                set: { values[property.key] = Self.format($0) }
            ))
            .fixedSize()
            Spacer()
        }
    }

    private static let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()

    private static func parse(_ hhmm: String) -> Date? {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]) else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
    }

    private static func format(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// A property's one-line hint, shown beneath its field; nothing when it declares none.
    @ViewBuilder
    private func helpText(_ property: AppProperty) -> some View {
        if let help = property.help, !help.isEmpty {
            Text(help)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// A labeled field row for the Edit dialog: the label with an optional trailing link, then
/// the field below.
struct EditFieldRow<Field: View>: View {
    let label: String
    var link: (title: String, action: () -> Void)? = nil
    @ViewBuilder let field: () -> Field

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                if let link {
                    Button(link.title, action: link.action)
                        .buttonStyle(.link)
                        .font(.callout)
                }
            }
            field()
        }
    }
}
