//
//  SettingsStore.swift
//  Deepscape
//

import Foundation

class SettingsStore {
    static let shared = SettingsStore()

    private var dict: [String: Any] = [:]
    private var defaults: [String: Any] = [:]
    /// The selected theme presets' values, served like settings but never written to
    /// `settings.json` (see `SettingsStore+Theme`).
    var theme: [String: Any] = [:]
    /// Each picker's option values, in schema order — what `repairInvalidChoices` checks a
    /// stored value against.
    private var choices: [String: [String]] = [:]
    private let fileURL: URL
    private let dirPath: String
    private let watcher = FSEventWatcher()
    private let debouncer = Debouncer()
    private var isSaving = false

    var onExternalChange: (() -> Void)?

    init() {
        dirPath = AppEnvironment.supportDir.path
        fileURL = AppEnvironment.settingsFile
    }

    // MARK: - Read

    func allValues() -> [String: Any] { dict.merging(theme) { _, theme in theme } }

    /// The theme wins, so a color or font left over in `settings.json` has no effect.
    func value(forKey key: String) -> Any? { theme[key] ?? dict[key] }

    func bool(forKey key: String) -> Bool {
        if let v = value(forKey: key) as? Bool { return v }
        return defaults[key] as? Bool ?? false
    }

    func integer(forKey key: String) -> Int {
        // `Int(exactly:)` rather than `Int(_:)`, which traps on a value no Int can hold — an
        // out-of-range or non-finite number hand-edited into settings.json.
        Int(exactly: double(forKey: key).rounded(.towardZero)) ?? 0
    }

    func double(forKey key: String) -> Double {
        Self.number(value(forKey: key)) ?? Self.number(defaults[key]) ?? 0
    }

    /// A stored value as a number: a JSON number, which may decode as either Int or Double,
    /// or a numeric string — a picker stores its option values as strings ("60").
    private static func number(_ value: Any?) -> Double? {
        switch value {
        case let v as Int: Double(v)
        case let v as Double: v
        case let v as String: Double(v)
        default: nil
        }
    }

    func string(forKey key: String) -> String {
        if let v = value(forKey: key) as? String { return v }
        return defaults[key] as? String ?? ""
    }

    /// The schema default for `key`, ignoring what's stored — the fallback for a setting whose
    /// stored value is blank or unusable.
    func defaultString(forKey key: String) -> String {
        defaults[key] as? String ?? ""
    }

    // MARK: - Write

    func set(_ value: Any, forKey key: String) {
        guard theme[key] == nil else {
            sessionLog("SettingsStore: \(key) belongs to a theme preset and can't be set directly")
            return
        }
        dict[key] = value
        save()
        let selectsPreset = ThemeSlot(rawValue: key) != nil
        if selectsPreset { theme = resolvedTheme() }
        notifyChanged()
        if selectsPreset { NotificationCenter.default.post(name: .themePresetsChanged, object: nil) }
    }

    /// Applies the current values across the app.
    func notifyChanged() {
        ResourceServer.invalidateTemplateCache()
        onExternalChange?()
    }

    /// For changes made while loading, before the file is written back as a whole.
    func setWithoutSaving(_ value: Any, forKey key: String) { dict[key] = value }

    func removeWithoutSaving(_ keys: [String]) {
        for key in keys { dict[key] = nil }
    }

    // MARK: - Defaults

    func registerDefaults(_ newDefaults: [String: Any]) {
        for (key, value) in newDefaults {
            defaults[key] = value
            // Fill missing keys into dict so they appear in the JSON file
            if dict[key] == nil {
                dict[key] = value
            }
        }
    }

    // MARK: - Choices

    /// Registers each picker's option values (schema order, top option first) and repairs any
    /// stored value that isn't one of them.
    func registerChoices(_ newChoices: [String: [String]]) {
        choices.merge(newChoices) { _, new in new }
        repairInvalidChoices()
    }

    /// Replaces a picker's stored value that matches none of its options — a value from a
    /// removed option, or a hand edit — with the top option, so the settings page never shows
    /// a blank drop-down. Returns whether anything changed.
    @discardableResult
    private func repairInvalidChoices() -> Bool {
        var repaired = false
        for (key, options) in choices {
            guard let top = options.first, let stored = dict[key],
                  !options.contains(where: { Self.matches(stored, option: $0) }) else { continue }
            sessionLog("SettingsStore: \(key) = \(stored) is not an option, resetting to \(top)")
            dict[key] = top
            repaired = true
        }
        return repaired
    }

    /// Whether a stored value selects `option`: the same string, or the same number — a
    /// numeric option ("60") may be hand-edited into settings.json as a bare JSON number.
    private static func matches(_ stored: Any, option: String) -> Bool {
        if let s = stored as? String { return s == option }
        guard let n = number(stored), let o = Double(option) else { return false }
        return n == o
    }

    // MARK: - File I/O

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        dict = json
    }

    func save() {
        isSaving = true
        defer {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.isSaving = false
            }
        }

        guard JSONSerialization.isValidJSONObject(dict) else { return }
        guard let data = try? JSONSerialization.data(
            withJSONObject: dict,
            options: [.prettyPrinted, .sortedKeys]
        ) else { return }

        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - File Watching

    func startWatching() {
        watcher.start(path: dirPath) { [weak self] paths in
            guard let self else { return }
            let settingsFile = self.fileURL.path
            for path in paths where path == settingsFile {
                self.debouncer.debounce(key: path) {
                    self.handleExternalChange()
                }
            }
        }
    }

    private func handleExternalChange() {
        guard !isSaving else { return }
        sessionLog("SettingsStore: external change detected, reloading settings.json")
        load()
        // Re-apply defaults for any keys that got removed
        for (key, value) in defaults {
            if dict[key] == nil {
                dict[key] = value
            }
        }
        if repairInvalidChoices() { save() }
        theme = resolvedTheme()
        notifyChanged()
        NotificationCenter.default.post(name: .themePresetsChanged, object: nil)
    }

    // MARK: - Diagnostics

    func reportUnknownKeys(knownKeys: Set<String>) {
        let unknown = Set(dict.keys).subtracting(knownKeys)
        if !unknown.isEmpty {
            sessionLog("SettingsStore: unknown keys in settings.json: \(unknown.sorted().joined(separator: ", "))")
        }
    }
}
