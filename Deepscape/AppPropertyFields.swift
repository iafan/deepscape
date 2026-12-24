//
//  AppPropertyFields.swift
//  Deepscape
//
//  The fields for a plugin app's declared `properties`: a plugin tab's own args in its Edit
//  dialog (`TabEditSheet`), and a toolbar wallpaper's in the Personalize dialog
//  (`PersonalizationView`). A dumb view
//  over a values dictionary; the host injects `loadProperties` to ask the app for its
//  runtime properties (`AppProperty.Patch`), keeping this buildable in the DeepscapePreview
//  target.
//

import SwiftUI

struct AppPropertyFields: View {
    /// The app whose properties these are, matched against `.appPropertiesChanged`.
    let app: String
    /// The properties the app's manifest declares.
    let properties: [AppProperty]
    @Binding var values: [String: String]
    /// The app's runtime properties, given the current values; nil when the app declares
    /// none or can't be asked.
    let loadProperties: (_ values: [String: String]) async -> [AppProperty.Patch]?

    /// The app's last answer, laid over `properties` for display. Refreshed whenever any
    /// value changes, so a choice list can follow another field (a pack's wallpapers follow
    /// the pack), and whenever the app reports its answers stale.
    @State private var patches: [AppProperty.Patch] = []
    /// Bumped on each `.appPropertiesChanged` for `app`, which re-runs the refresh.
    @State private var revision = 0

    private struct Refresh: Equatable {
        var values: [String: String]
        var revision: Int
    }

    var body: some View {
        ForEach(AppProperty.resolve(properties, patches: patches)) { property in
            field(property)
        }
        .task(id: Refresh(values: values, revision: revision)) { await refreshProperties() }
        .onReceive(NotificationCenter.default.publisher(for: .appPropertiesChanged)) { note in
            if note.object as? String == app { revision += 1 }
        }
    }

    /// Seed values for `properties` from existing args, falling back to each default. A font
    /// always seeds as one of the theme's fonts (`AppProperty.themeFont`).
    static func seed(_ properties: [AppProperty], from args: [String: String]) -> [String: String] {
        var seeded: [String: String] = [:]
        for property in properties {
            let value = args[property.key] ?? property.default ?? ""
            seeded[property.key] = property.type == .font ? property.themeFont(value) : value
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
            let value = property.type.isPath && raw.hasPrefix("~")
                ? (raw as NSString).expandingTildeInPath : raw
            if !value.isEmpty { args[property.key] = value }
        }
        return args
    }

    /// Loads the app's runtime properties. A dynamic enum whose value isn't among its choices
    /// — empty, or stale after the field it follows changed (a wallpaper id from the previous
    /// pack) — takes its first choice, the one an app falls back to showing. The dropdown then
    /// names (and stores) what's rendered rather than a blank. That changes `values`, which
    /// re-runs this — so a field whose choices follow it (a pack's wallpapers) fills next.
    private func refreshProperties() async {
        let loaded = await loadProperties(values) ?? []
        if Task.isCancelled { return }
        patches = loaded
        let resolved = AppProperty.resolve(properties, patches: loaded)
        for (declared, property) in zip(properties, resolved) where declared.hasDynamicOptions {
            guard let options = property.options, let first = options.first else { continue }
            if !options.contains(where: { $0.value == values[property.key] }) {
                values[property.key] = first.value
                return
            }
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

        case .enum, .font:
            EditFieldRow(label: property.displayLabel + ":") {
                Picker("", selection: binding(for: property.key)) {
                    choices(property)
                }
                .labelsHidden()
                helpText(property)
            }

        case .time:
            EditFieldRow(label: property.displayLabel + ":") {
                timeField(property)
                helpText(property)
            }

        case .rgbColor, .rgbaColor:
            EditFieldRow(label: property.displayLabel + ":") {
                colorField(property)
                helpText(property)
            }

        case .file, .folder:
            EditFieldRow(label: property.displayLabel + ":") {
                PathField(placeholder: property.placeholder ?? "", text: binding(for: property.key),
                          kind: property.type == .folder ? .folder : .file)
                helpText(property)
            }

        case .string, .number:
            EditFieldRow(label: property.displayLabel + ":") {
                TextField(property.placeholder ?? "", text: binding(for: property.key))
                    .singleLineInput(binding(for: property.key),
                                     keeping: property.type == .number ? .firstLine : .joinedLines)
                helpText(property)
            }
        }
    }

    /// An enum's or font's choices, plus a blank entry holding the current value when they
    /// don't include it (an app's list yet to load, or a declared enum's value outside its
    /// options), so the picker always has a tag for its selection.
    @ViewBuilder
    private func choices(_ property: AppProperty) -> some View {
        let options = property.choices
        let current = values[property.key] ?? ""
        ForEach(options, id: \.value) { option in
            Text(option.label).tag(option.value)
        }
        if !options.contains(where: { $0.value == current }) {
            Text("").tag(current)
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

    /// An `rgbColor` or `rgbaColor` field: a color well beside the stored hex. An empty value
    /// — the app's own default — shows "Default" and a clear well until a color is picked;
    /// Reset empties it again. An `rgbColor` drops the alpha the well can't hide, so it
    /// stores "#rrggbb" and the app never sees a translucent value it didn't ask for.
    private func colorField(_ property: AppProperty) -> some View {
        let current = values[property.key] ?? ""
        let withAlpha = property.type == .rgbaColor
        return HStack {
            ColorPicker("", selection: Binding(
                get: { RGBAColor(hex: current)?.color ?? .clear },
                set: { color in
                    var rgba = RGBAColor(NSColor(color))
                    if !withAlpha { rgba.alpha = 1 }
                    let hex = rgba.hexString
                    values[property.key] = withAlpha ? hex : String(hex.prefix(7))
                }
            ), supportsOpacity: withAlpha)
            .labelsHidden()
            Text(current.isEmpty ? "Default" : current)
                .foregroundStyle(.secondary)
                .monospaced(!current.isEmpty)
            Spacer()
            if !current.isEmpty && property.required != true {
                Button("Reset") { values[property.key] = "" }
                    .buttonStyle(.link)
            }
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
