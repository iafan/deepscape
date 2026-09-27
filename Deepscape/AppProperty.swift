//
//  AppProperty.swift
//  Deepscape
//
//  One editable argument a plugin app declares in its `manifest.json`. The Edit
//  dialog (`TabEditSheet`'s `.plugin` mode) renders a field per property, seeded
//  from and written back to the surface's `args`. Kept free of any app/manager
//  dependency so the sheet stays buildable in the DeepscapePreview target.
//
//  A `path`-typed property is also the single source of truth for which arg keys
//  Deepscape resolves as filesystem paths at config load (see
//  `PluginManager.resolvePathsFor`), replacing the separate `resolvePathsFor` list.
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
    /// them is dynamic: its choices come from the app (see `hasDynamicOptions`).
    var options: [Option]?
    /// When true, the dialog blocks submit while the value is blank.
    var required: Bool?
    /// Optional one-line hint shown beneath the field.
    var help: String?

    var id: String { key }

    /// The label to display: the explicit `label`, else the raw key.
    var displayLabel: String { label ?? key }

    /// An `.enum` that declares no `options` asks its app for them (`GET options/<key>`, see
    /// `PluginManager.fetchOptions`), re-asking as other fields change — for choices that
    /// depend on what's installed or on another field's value.
    var hasDynamicOptions: Bool { type == .enum && options == nil }

    enum PropertyType: String, Codable {
        case string
        case path
        case bool
        case number
        case `enum`
        /// A time of day as "HH:MM"; empty when never set.
        case time
    }

    /// One choice of an `.enum`, from the manifest's `options` or its app's dynamic list: the
    /// stored `value` and the `label` shown for it.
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
