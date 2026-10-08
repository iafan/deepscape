//
//  AppProperty.swift
//  Deepscape
//
//  One editable argument a plugin app declares in its `manifest.json`. The Edit
//  dialog (`TabEditSheet`'s `.plugin` mode) renders a field per property, seeded
//  from and written back to the surface's `args`. Kept free of any app/manager
//  dependency so the sheet stays buildable in the DeepscapePreview target.
//
//  A `file`- or `folder`-typed property is also what marks an arg key as a filesystem path,
//  which Deepscape resolves relative to the config at load (see `PluginManager.pathKeys`).
//
//  An app that declares `dynamicProperties` refines its properties at runtime: it answers
//  `GET properties?<args>` with a `Patch` per property it updates (an enum's choices, say),
//  and reports `properties-changed` when those answers go stale.
//

import Foundation

/// A single user-editable plugin argument, as declared in a manifest's `properties`.
struct AppProperty: Codable, Equatable, Identifiable {
    /// The `args` key this property reads and writes (e.g. `"file"`).
    var key: String
    /// Human label for the field; falls back to `key` when omitted.
    var label: String?
    /// How the value is edited and interpreted. Defaults to `.string`.
    var type: PropertyType
    /// Seed value used when the surface has no value for `key` yet.
    var `default`: String?
    /// Field placeholder shown while empty.
    var placeholder: String?
    /// Allowed choices for an `.enum` field; ignored for other types. An `.enum` without
    /// them is dynamic: its choices come from the app's runtime properties (see
    /// `hasDynamicOptions`).
    var options: [Option]?
    /// When true, the dialog blocks submit while the value is blank.
    var required: Bool?
    /// Optional one-line hint shown beneath the field.
    var help: String?

    var id: String { key }

    /// The label to display: the explicit `label`, else the raw key.
    var displayLabel: String { label ?? key }

    /// An `.enum` that declares no `options` takes them from its app's runtime properties
    /// (`Patch`) — for choices that depend on what's installed or on another field's value.
    var hasDynamicOptions: Bool { type == .enum && options == nil }

    /// The choices a picker field offers: a `.font`'s are the theme's fonts, an `.enum`'s
    /// its `options`.
    var choices: [Option] { type == .font ? Self.themeFonts : options ?? [] }

    /// The theme's fonts a `.font` property picks from, labeled as in Settings → Typography.
    /// Each value is a font role, named as the theme's own font pickers name it (e.g.
    /// `typography.headingFont`); a page linking `deepscape://theme.css` reads the family as
    /// `var(--deepscape-font-<role>)`, which follows the setting live.
    static let themeFonts: [Option] = [
        Option(value: "accent", label: "Accent font"),
        Option(value: "regular", label: "Regular font"),
        Option(value: "mono", label: "Monospace font"),
    ]

    /// The theme font a `.font` property shows for `value`: the value when it names one of
    /// `themeFonts`, else the declared `default`, else the regular font — so an empty or
    /// bogus value (from a hand-edited config) reads as a real font, not a blank choice.
    func themeFont(_ value: String) -> String {
        let fonts = Set(Self.themeFonts.map(\.value))
        if fonts.contains(value) { return value }
        if let declared = self.default, fonts.contains(declared) { return declared }
        return "regular"
    }

    /// An app's runtime update to the declared property of the same `key`: each field it sets
    /// replaces the declared one. It can't change the `type`, so a field never changes what
    /// it stores, nor the `default` or `required`, which the dialog applies from the manifest
    /// as it opens.
    struct Patch: Decodable, Equatable {
        var key: String
        var label: String?
        var placeholder: String?
        var options: [Option]?
        var help: String?
    }

    /// `declared`, in its order, with each patch laid over the property of its key. A patch
    /// for a key the manifest doesn't declare is ignored.
    static func resolve(_ declared: [AppProperty], patches: [Patch]) -> [AppProperty] {
        let byKey = Dictionary(patches.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        return declared.map { property in
            guard let patch = byKey[property.key] else { return property }
            var patched = property
            if let label = patch.label { patched.label = label }
            if let placeholder = patch.placeholder { patched.placeholder = placeholder }
            if let options = patch.options { patched.options = options }
            if let help = patch.help { patched.help = help }
            return patched
        }
    }

    enum PropertyType: String, Codable {
        case string
        /// A filesystem path to a file; the dialog's Choose… button picks files only.
        case file
        /// A filesystem path to a folder; the dialog's Choose… button picks folders only.
        case folder
        case bool
        case number
        case `enum`
        /// A time of day as "HH:MM"; empty when never set.
        case time
        /// An opaque sRGB color as "#rrggbb"; empty when never set.
        case rgbColor
        /// An sRGB color with alpha as "#rrggbbaa"; empty when never set.
        case rgbaColor
        /// One of the theme's fonts (`themeFonts`), picked from a fixed list.
        case font

        /// Whether the value is a filesystem path, resolved against its config and
        /// tilde-expanded when typed.
        var isPath: Bool { self == .file || self == .folder }
    }

    /// One choice of an `.enum`, from the manifest's `options` or its app's runtime
    /// properties: the stored `value` and the `label` shown for it.
    struct Option: Codable, Equatable, Hashable {
        var value: String
        var label: String
    }

    private enum CodingKeys: String, CodingKey {
        case key, label, type, `default`, placeholder, options, required, help
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        // An unknown/absent type degrades to a plain string field rather than failing the
        // whole manifest decode — one bad property shouldn't make an app un-editable.
        type = (try? c.decodeIfPresent(PropertyType.self, forKey: .type)) ?? .string
        `default` = try c.decodeIfPresent(String.self, forKey: .default)
        placeholder = try c.decodeIfPresent(String.self, forKey: .placeholder)
        options = try c.decodeIfPresent([Option].self, forKey: .options)
        required = try c.decodeIfPresent(Bool.self, forKey: .required)
        help = try c.decodeIfPresent(String.self, forKey: .help)
    }

    init(key: String, label: String? = nil, type: PropertyType = .string,
         default defaultValue: String? = nil, placeholder: String? = nil,
         options: [Option]? = nil, required: Bool? = nil, help: String? = nil) {
        self.key = key
        self.label = label
        self.type = type
        self.default = defaultValue
        self.placeholder = placeholder
        self.options = options
        self.required = required
        self.help = help
    }
}

extension Notification.Name {
    /// Posted by `PluginManager` when an app reports `properties-changed`; `object` is the
    /// app's name. Open `AppPropertyFields` for that app ask for its runtime properties again.
    static let appPropertiesChanged = Notification.Name("appPropertiesChanged")
}
