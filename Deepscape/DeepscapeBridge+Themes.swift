//
//  DeepscapeBridge+Themes.swift
//  Deepscape
//
//  The bridge calls behind the preset lists in Settings and the theme editor. Values cross it
//  under their setting keys without a light/dark suffix (`colors.bg`, `typography.fontMono`), as
//  the editor's schemas name them.
//

import Foundation

extension DeepscapeBridge {
    /// Handles `action` if it's a theme call; returns whether it was.
    func handleThemeAction(_ action: String, body: [String: Any],
                           reply: (Any?, String?) -> Void) -> Bool {
        let store = ThemePresetStore.shared
        let kind = (body["kind"] as? String).flatMap(ThemePresetKind.init(rawValue:))

        switch action {
        case "openThemeEditor":
            AppMenuActions.showThemeEditor()
            reply(nil, nil)

        case "getThemePresets":
            var result: [String: Any] = [:]
            for kind in ThemePresetKind.allCases {
                result[kind.rawValue] = store.entries(kind).map {
                    ["id": $0.id, "name": $0.name, "section": $0.section.rawValue]
                }
            }
            result["selected"] = Dictionary(uniqueKeysWithValues: ThemeSlot.allCases.map {
                ($0.settingKey, SettingsStore.shared.string(forKey: $0.settingKey))
            })
            reply(result, nil)

        case "loadThemePreset":
            guard let kind, let id = body["id"] as? String else { reply(nil, "Missing kind or id"); break }
            guard let preset = store.preset(id: id, kind: kind) else { reply(nil, nil); break }
            reply(["id": preset.id, "name": preset.name, "meta": preset.meta,
                   "editable": ThemePresetStore.isEditable(id: preset.id),
                   "values": Self.prefixed(preset.values, kind)] as [String: Any], nil)

        case "saveThemePreset":
            guard let kind, let id = body["id"] as? String,
                  let values = body["values"] as? [String: Any] else { reply(nil, "Missing preset"); break }
            do {
                try store.save(id: id, kind: kind, values: Self.unprefixed(values, kind))
                reply(["id": id], nil)
            } catch {
                reply(nil, error.localizedDescription)
            }

        case "saveThemePresetAs":
            guard let kind, let name = body["name"] as? String,
                  let values = body["values"] as? [String: Any] else { reply(nil, "Missing preset"); break }
            do {
                let id = try store.saveAs(
                    name: name, kind: kind, values: Self.unprefixed(values, kind),
                    sourceID: body["sourceID"] as? String, replacing: body["replacing"] as? Bool ?? false)
                reply(["id": id], nil)
            } catch ThemePresetStore.SaveError.nameTaken {
                // Not a failure: the page asks whether to replace it.
                reply(["nameTaken": true], nil)
            } catch {
                reply(nil, error.localizedDescription)
            }

        case "renderThemeStylesheet":
            let values = body["values"] as? [String: Any] ?? [:]
            let colors = ThemePresetFile.complete(
                Self.unprefixed(values, .colors), kind: .colors, rules: store.rules)
            let typography = ThemePresetFile.complete(
                Self.unprefixed(values, .typography), kind: .typography, rules: store.rules)
            guard let css = ThemeStylesheet.render(colors: colors.values,
                                                   typography: typography.values) else {
                reply(nil, "The stylesheet can\u{2019}t be read")
                break
            }
            reply(["css": css, "problems": colors.problems + typography.problems] as [String: Any], nil)

        default:
            return false
        }
        return true
    }

    private static func prefixed(_ values: [String: Any], _ kind: ThemePresetKind) -> [String: Any] {
        Dictionary(uniqueKeysWithValues: values.map { (kind.keyPrefix + $0.key, $0.value) })
    }

    private static func unprefixed(_ values: [String: Any], _ kind: ThemePresetKind) -> [String: Any] {
        Dictionary(uniqueKeysWithValues: values.compactMap { key, value in
            key.hasPrefix(kind.keyPrefix) ? (String(key.dropFirst(kind.keyPrefix.count)), value) : nil
        })
    }
}
