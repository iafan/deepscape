//
//  SettingsStore+Theme.swift
//  Deepscape
//
//  Serves the selected presets' values under setting keys: `colors.bg.dark` is the dark theme's
//  background, `typography.fontMono` the typography preset's monospace font. Callers read them
//  like any other setting, but they live in preset files (see `ThemePresetStore`);
//  `settings.json` holds only which presets are selected.
//

import Foundation

extension SettingsStore {
    /// The selected presets' values by setting key. Until defaults are registered, an unset
    /// selection means the built-in default.
    func resolvedTheme() -> [String: Any] {
        var theme: [String: Any] = [:]
        for slot in ThemeSlot.allCases {
            let selected = string(forKey: slot.settingKey)
            let id = selected.isEmpty ? slot.defaultID : selected
            let preset = ThemePresetStore.shared.selectedPreset(for: slot, id: id)
            for (key, value) in preset?.values ?? [:] { theme[slot.valueKey(key)] = value }
        }
        return theme
    }

    /// Re-reads the selected presets after a preset file changed, and restyles the app if that
    /// changed any value in use.
    func themeFilesChanged() {
        let next = resolvedTheme()
        if !(next as NSDictionary).isEqual(to: theme) {
            theme = next
            notifyChanged()
        }
        NotificationCenter.default.post(name: .themePresetsChanged, object: nil)
    }

    /// Moves theme values stored in `settings.json` itself into presets. Any that differ from the
    /// defaults are saved as the user's own preset, which is then selected, so the app keeps its
    /// look. The file is backed up first, and left as it is if a preset can't be saved.
    ///
    /// Once a preset is selected, such keys are leftovers and are only removed.
    func migrateStoredTheme() {
        let presets = ThemePresetStore.shared
        let stored = allValues()
        var storedKeys: [String] = []
        var changed: [ThemeSlot: [String: Any]] = [:]
        for slot in ThemeSlot.allCases {
            guard let defaults = presets.preset(id: slot.defaultID, kind: slot.kind)?.values else { return }
            var values = defaults
            for key in defaults.keys {
                guard let raw = stored[slot.valueKey(key)] else { continue }
                storedKeys.append(slot.valueKey(key))
                if let value = presets.rules.normalized(raw, key: key, kind: slot.kind) {
                    values[key] = value
                } else {
                    sessionLog("SettingsStore: dropping invalid \(slot.valueKey(key)): \(raw)")
                }
            }
            if !(values as NSDictionary).isEqual(to: defaults) { changed[slot] = values }
        }
        guard !storedKeys.isEmpty else { return }

        let alreadySelected = ThemeSlot.allCases.contains { stored[$0.settingKey] != nil }
        if !alreadySelected {
            do {
                try backUpBeforeThemes()
                for (slot, values) in changed {
                    let id = try saveMigrated(values, for: slot)
                    setWithoutSaving(id, forKey: slot.settingKey)
                }
            } catch {
                sessionLog("SettingsStore: theme migration failed: \(error.localizedDescription)")
                return
            }
        }
        removeWithoutSaving(storedKeys)
        sessionLog("SettingsStore: removed \(storedKeys.count) theme values from settings.json; "
            + "\(alreadySelected ? 0 : changed.count) saved as presets")
    }

    private func saveMigrated(_ values: [String: Any], for slot: ThemeSlot) throws -> String {
        let base = switch slot {
        case .light: "My Light Theme"
        case .dark: "My Dark Theme"
        case .typography: "My Typography"
        }
        // The debug and release builds share the presets folder, so the name may be taken by the
        // other's migration.
        for number in 1... {
            do {
                return try ThemePresetStore.shared.saveAs(
                    name: number == 1 ? base : "\(base) \(number)", kind: slot.kind, values: values,
                    sourceID: nil, replacing: false)
            } catch ThemePresetStore.SaveError.nameTaken {
                continue
            }
        }
        fatalError("unreachable: the loop ends only by returning or throwing")
    }

    private func backUpBeforeThemes() throws {
        let backup = AppEnvironment.perBuildSupportFile("settings-before-themes.json")
        guard !FileManager.default.fileExists(atPath: backup.path) else { return }
        try FileManager.default.copyItem(at: AppEnvironment.settingsFile, to: backup)
    }
}
