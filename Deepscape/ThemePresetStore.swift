//
//  ThemePresetStore.swift
//  Deepscape
//
//  Lists, reads and saves theme presets from their three sources: the ones built into the app,
//  the user's files in `~/.deepscape/themes/`, and the themes of an installed Ghostty. Only the
//  user's can be written. Files are read when asked for rather than cached: the few reads happen
//  on a selection, a file change or an open settings page, never per color lookup (the selected
//  presets' values are held by `SettingsStore`). Main-thread only.
//

import Foundation

extension Notification.Name {
    /// The available presets, a preset's file or the selection changed.
    static let themePresetsChanged = Notification.Name("ThemePresetsChanged")
}

final class ThemePresetStore {
    static let shared = ThemePresetStore()

    /// The groups a preset list is shown in, in this order.
    enum Section: String {
        case standard = "default", builtin, user, ghostty
    }

    struct Entry {
        let id: String
        let name: String
        let section: Section
    }

    enum SaveError: LocalizedError {
        case readOnly, emptyName, nameTaken, invalidValues([String])

        var errorDescription: String? {
            switch self {
            case .readOnly: "This preset can\u{2019}t be changed. Use Save As\u{2026}"
            case .emptyName: "Enter a name that has letters or digits."
            case .nameTaken: "A preset with this name already exists."
            case .invalidValues(let problems): "Can\u{2019}t save: " + problems.joined(separator: "; ")
            }
        }
    }

    /// Prefixes that keep the sources' ids apart. A user id is a filename and never contains a
    /// colon, so no user file can stand in for a built-in preset.
    private static let builtinPrefix = "builtin:"
    private static let ghosttyPrefix = "ghostty:"

    let rules: ThemePresetRules

    private let watcher = FSEventWatcher()
    private let debouncer = Debouncer()
    /// The problems last logged for each file or slot, so each is logged once and again only
    /// after it changes.
    private var reported: [String: [String]] = [:]

    private init() {
        rules = Self.loadRules()
    }

    // MARK: - Locations

    private static func builtinDirectory(_ kind: ThemePresetKind) -> URL? {
        Bundle.main.resourceURL?.appendingPathComponent("resources/themes/\(kind.rawValue)")
    }

    private static var userRoot: URL { AppEnvironment.supportFile("themes") }

    static func userDirectory(_ kind: ThemePresetKind) -> URL {
        userRoot.appendingPathComponent(kind.rawValue, isDirectory: true)
    }

    private static func isUserID(_ id: String) -> Bool {
        !id.isEmpty && !id.hasPrefix(".") && !id.contains("/") && !id.contains(":")
    }

    private func fileURL(id: String, kind: ThemePresetKind) -> URL? {
        if id.hasPrefix(Self.builtinPrefix) {
            let name = String(id.dropFirst(Self.builtinPrefix.count))
            guard Self.isUserID(name) else { return nil }
            return Self.builtinDirectory(kind)?.appendingPathComponent(name + ".json")
        }
        guard Self.isUserID(id) else { return nil }
        return Self.userDirectory(kind).appendingPathComponent(id + ".json")
    }

    // MARK: - Built-in rules

    private static func loadRules() -> ThemePresetRules {
        func values(_ name: String, _ kind: ThemePresetKind) -> [String: Any] {
            guard let url = builtinDirectory(kind)?.appendingPathComponent(name + ".json"),
                  let data = try? Data(contentsOf: url),
                  let object = try? ThemePresetFile.object(from: data) else {
                sessionLog("ThemePresetStore: built-in preset \(name) can't be read")
                return [:]
            }
            return object[kind.rawValue] as? [String: Any] ?? [:]
        }
        var choices: [String: [String]] = [:]
        if let url = Bundle.main.resourceURL?
            .appendingPathComponent("resources/theme-editor/typography.json"),
           let data = try? Data(contentsOf: url),
           let groups = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for setting in groups.flatMap({ $0["settings"] as? [[String: Any]] ?? [] }) {
                guard let key = setting["key"] as? String,
                      let options = setting["options"] as? [[String: Any]] else { continue }
                choices[String(key.dropFirst(ThemePresetKind.typography.keyPrefix.count))] =
                    options.compactMap { $0["value"] as? String }
            }
        }
        return ThemePresetRules(light: values("default-light", .colors),
                                dark: values("default-dark", .colors),
                                typography: values("default", .typography),
                                choices: choices)
    }

    // MARK: - Reading

    /// Every preset of `kind`: Default first, then other built-in ones, the user's, and Ghostty's.
    func entries(_ kind: ThemePresetKind) -> [Entry] {
        let defaults = ThemeSlot.allCases.filter { $0.kind == kind }.map(\.defaultID)
        let builtin = ids(in: Self.builtinDirectory(kind)).map { Self.builtinPrefix + $0 }
            .filter { !defaults.contains($0) }
        let user = ids(in: Self.userDirectory(kind))

        func named(_ ids: [String], _ section: Section) -> [Entry] {
            ids.compactMap { preset(id: $0, kind: kind) }
                .map { Entry(id: $0.id, name: $0.name, section: section) }
        }
        func sorted(_ entries: [Entry]) -> [Entry] {
            entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        // A Ghostty theme's name is its filename, so listing hundreds reads none of them.
        let ghostty = kind == .colors
            ? GhosttyThemeFiles.all().keys.map {
                Entry(id: Self.ghosttyPrefix + $0, name: $0, section: .ghostty)
            }
            : []
        return named(defaults, .standard) + sorted(named(builtin, .builtin))
            + sorted(named(user, .user)) + sorted(ghostty)
    }

    private func ids(in directory: URL?) -> [String] {
        guard let directory,
              let urls = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        else { return [] }
        return urls.filter { $0.pathExtension == "json" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .filter { Self.isUserID($0) }
    }

    /// The preset with this id, or nil when it's missing or unreadable. Problems with its file
    /// are logged.
    func preset(id: String, kind: ThemePresetKind) -> ThemePreset? {
        if id.hasPrefix(Self.ghosttyPrefix) { return ghosttyPreset(id: id, kind: kind) }
        guard let url = fileURL(id: id, kind: kind),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let contents = try ThemePresetFile.read(Data(contentsOf: url), kind: kind, rules: rules)
            report(contents.problems.map { "\(url.path): \($0), using the default" }, for: url.path)
            return ThemePreset(id: id, kind: kind, name: contents.name ?? id,
                               values: contents.values, meta: contents.meta)
        } catch {
            report(["can't read \(url.path): \(Self.describe(error))"], for: url.path)
            return nil
        }
    }

    private func ghosttyPreset(id: String, kind: ThemePresetKind) -> ThemePreset? {
        let name = String(id.dropFirst(Self.ghosttyPrefix.count))
        guard kind == .colors, let url = GhosttyThemeFiles.all()[name] else { return nil }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            guard let colors = GhosttyTheme.colors(from: text, fallback: { dark in
                dark ? rules.dark : rules.light
            }) else {
                throw ThemePresetFile.ReadError(
                    errorDescription: "the theme sets no background or foreground color")
            }
            report([], for: url.path)
            return ThemePreset(id: id, kind: kind, name: name, values: colors, meta: [:])
        } catch {
            report(["can't read \(url.path): \(Self.describe(error))"], for: url.path)
            return nil
        }
    }

    /// The preset selected for `slot`, or its default when the selected one isn't available.
    /// The selection itself is kept, so restoring the file brings the preset back.
    func selectedPreset(for slot: ThemeSlot, id: String) -> ThemePreset? {
        if let preset = preset(id: id, kind: slot.kind) {
            report([], for: slot.settingKey)
            return preset
        }
        report(["\(slot.settingKey): \"\(id)\" isn't available, using \(slot.defaultID)"],
               for: slot.settingKey)
        return preset(id: slot.defaultID, kind: slot.kind)
    }

    /// JSON parser errors keep the useful part (what's wrong and where) out of
    /// `localizedDescription`.
    private static func describe(_ error: Error) -> String {
        (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription
    }

    private func report(_ problems: [String], for source: String) {
        guard reported[source] ?? [] != problems else { return }
        reported[source] = problems
        for problem in problems { sessionLog("ThemePresetStore: \(problem)") }
    }

    // MARK: - Saving

    static func isEditable(id: String) -> Bool { isUserID(id) }

    /// Writes `values` to the user preset `id`, keeping the rest of its file.
    func save(id: String, kind: ThemePresetKind, values: [String: Any]) throws {
        guard Self.isEditable(id: id), let url = fileURL(id: id, kind: kind) else { throw SaveError.readOnly }
        var object: [String: Any] = ["name": id]
        if FileManager.default.fileExists(atPath: url.path) {
            object = try ThemePresetFile.object(from: Data(contentsOf: url))
        }
        try write(object, values: values, kind: kind, to: url)
        SettingsStore.shared.themeFilesChanged()
    }

    /// Saves `values` as a new user preset called `name` and returns its id. Everything else in
    /// the source preset's file (its `meta`, above all) is copied along. Throws `nameTaken` when
    /// the file exists, unless `replacing`.
    func saveAs(name: String, kind: ThemePresetKind, values: [String: Any],
                sourceID: String?, replacing: Bool) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = Self.fileName(for: name)
        guard !id.isEmpty, let url = fileURL(id: id, kind: kind) else { throw SaveError.emptyName }
        guard replacing || !FileManager.default.fileExists(atPath: url.path) else {
            throw SaveError.nameTaken
        }

        var object: [String: Any] = [:]
        if let sourceID, let source = fileURL(id: sourceID, kind: kind),
           let data = try? Data(contentsOf: source) {
            object = (try? ThemePresetFile.object(from: data)) ?? [:]
        }
        object["name"] = name
        try write(object, values: values, kind: kind, to: url)
        SettingsStore.shared.themeFilesChanged()
        return id
    }

    private func write(_ object: [String: Any], values: [String: Any],
                       kind: ThemePresetKind, to url: URL) throws {
        let (complete, problems) = ThemePresetFile.complete(values, kind: kind, rules: rules)
        guard problems.isEmpty else { throw SaveError.invalidValues(problems) }
        var object = object
        object[kind.rawValue] = (object[kind.rawValue] as? [String: Any] ?? [:])
            .merging(complete) { _, new in new }
        let data = try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        sessionLog("ThemePresetStore: saved \(url.path)")
    }

    /// `name` as a filename: lowercase letters and digits, with a dash for each run of anything
    /// else. Empty when the name has neither.
    static func fileName(for name: String) -> String {
        name.lowercased()
            .split { !($0.isLetter || $0.isNumber) }
            .joined(separator: "-")
            .prefix(80).description
    }

    // MARK: - Watching

    /// Follow edits to the user's preset files. The folders are created so there's somewhere to
    /// drop a file, and something to watch.
    func startWatching() {
        for kind in ThemePresetKind.allCases {
            try? FileManager.default.createDirectory(
                at: Self.userDirectory(kind), withIntermediateDirectories: true)
        }
        watcher.start(path: Self.userRoot.path) { [weak self] _ in
            self?.debouncer.debounce(key: "themes") {
                SettingsStore.shared.themeFilesChanged()
            }
        }
    }
}
