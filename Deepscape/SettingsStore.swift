//
//  SettingsStore.swift
//  Deepscape
//

import Foundation

class SettingsStore {
    static let shared = SettingsStore()

    private var dict: [String: Any] = [:]
    private var defaults: [String: Any] = [:]
    private let fileURL: URL
    private let dirPath: String
    private let watcher = FSEventWatcher()
    private let debouncer = FSEventDebouncer()
    private var isSaving = false

    var onExternalChange: (() -> Void)?

    init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".deepscape")
        dirPath = dir.path
        fileURL = dir.appendingPathComponent("settings.json")
    }

    // MARK: - Read

    func allValues() -> [String: Any] { dict }

    func value(forKey key: String) -> Any? { dict[key] }

    func bool(forKey key: String) -> Bool {
        if let v = dict[key] as? Bool { return v }
        return defaults[key] as? Bool ?? false
    }

    func integer(forKey key: String) -> Int {
        if let v = dict[key] as? Int { return v }
        // JSON numbers may decode as Double
        if let v = dict[key] as? Double { return Int(v) }
        return defaults[key] as? Int ?? 0
    }

    func string(forKey key: String) -> String {
        if let v = dict[key] as? String { return v }
        return defaults[key] as? String ?? ""
    }

    // MARK: - Write

    func set(_ value: Any, forKey key: String) {
        dict[key] = value
        save()
        ResourceServer.invalidateTemplateCache()
        onExternalChange?()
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
                self.debouncer.debounce(path: path) {
                    self.handleExternalChange()
                }
            }
        }
    }

    private func handleExternalChange() {
        guard !isSaving else { return }
        debugLog("SettingsStore: external change detected, reloading settings.json")
        load()
        // Re-apply defaults for any keys that got removed
        for (key, value) in defaults {
            if dict[key] == nil {
                dict[key] = value
            }
        }
        ResourceServer.invalidateTemplateCache()
        onExternalChange?()
    }

    // MARK: - Diagnostics

    func reportUnknownKeys(knownKeys: Set<String>) {
        let unknown = Set(dict.keys).subtracting(knownKeys)
        if !unknown.isEmpty {
            debugLog("SettingsStore: unknown keys in settings.json: \(unknown.sorted().joined(separator: ", "))")
        }
    }
}
