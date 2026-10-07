//
//  KeyboardConfig.swift
//  Deepscape
//
//  Loads the keymap data that wires keys to commands. The shipped keymap is
//  `resources/keyboard/keyboard.json` in the bundle; a user file at
//  `~/.deepscape/keyboard.json`, when present, takes its place (whole-file override —
//  per-key merging can layer on later). The data references commands *by id*; this builder
//  resolves those ids against the registry the `LeaderKeyManager` extensions populate,
//  skipping (and logging) any unknown id so a stale user override degrades gracefully
//  rather than crashing.
//
//  See `KeyLayer` for the runtime model and `KeyCommand` for the behavior side.
//

import AppKit

// MARK: - JSON model

private struct KeyboardConfigFile: Decodable {
    let version: Int
    /// How near-simultaneous (milliseconds) two presses must be to read as a chord. Optional;
    /// the runtime default lives on `LayerStack.comboTerm`.
    let comboTerm: Int?
    /// Per-command metadata, keyed by command id. The single source of truth for a
    /// command's flags — code registers only the id's handler. A command with all-default
    /// flags may be omitted.
    let commands: [String: CommandMeta]?
    /// Layers keyed by name. The base layer is the one whose trigger type is "leader";
    /// every other is reached via a `keydown` `{ "layer": "<name>" }` action.
    ///
    /// Layers and binding entries also carry a `description`, documenting each binding for
    /// whoever reads or edits the keymap; the app has no use for it, so it isn't decoded.
    let layers: [String: LayerConfig]
}

private struct CommandMeta: Decodable {
    /// The command moves focus/selection, so leader mode keeps its highlight up instead of
    /// dismissing it. Default false.
    let navigation: Bool?
    /// Invoking the command drops leader mode (e.g. opening a menu). Default false.
    let exitsCommandMode: Bool?
    /// The command runs while the target window has a sheet up (see `KeyCommand`). Default false.
    let allowedWithSheet: Bool?
}

private struct LayerConfig: Decodable {
    let trigger: TriggerConfig?
    let combos: [ComboConfig]?
    let keypress: [String: CommandRef]?
    let keydown: [String: KeyActionConfig]?
    let keyup: [String: CommandRef]?
    let enter: CommandRef?
    let cancel: CommandRef?
    /// A capture-command id: the modal catch-all for keys this layer doesn't bind (see
    /// `KeyLayer.capture`). Resolved against the capture-handler registry, not `commands`.
    let capture: CommandRef?
}

/// A binding's command id, written either bare (`"tab.next"`) or as an object
/// (`{ "command": "tab.next", "description": "…" }`). The object form exists so the shipped
/// keymap can document every entry; bare ids keep older user overrides loading.
private struct CommandRef: Decodable {
    let id: String

    private enum CodingKeys: String, CodingKey { case command }

    init(from decoder: Decoder) throws {
        if let id = try? decoder.singleValueContainer().decode(String.self) {
            self.id = id
        } else {
            id = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .command)
        }
    }
}

/// A chord: the physical keys that must be held together and the virtual-key name they resolve
/// to. That name is what the edge maps (`keypress`/`keydown`/`keyup`) bind against.
private struct ComboConfig: Decodable {
    let keys: [String]
    let name: String
}

private struct TriggerConfig: Decodable {
    let type: String   // "leader" (base) — on-demand layers omit the trigger
}

/// A `keydown` value: a command (see `CommandRef`), or `{ "layer": "<name>" }` to enter a
/// layer while the key is held.
private enum KeyActionConfig: Decodable {
    case command(String)
    case enterLayer(String)

    private struct LayerRef: Decodable { let layer: String }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let ref = try? container.decode(LayerRef.self) {
            self = .enterLayer(ref.layer)
        } else {
            self = .command(try container.decode(CommandRef.self).id)
        }
    }
}

// MARK: - Key names

/// Maps the friendly key names used in `keyboard.json` to a `KeyID`, so the data reads in
/// QMK-ish names rather than raw numbers. Modifier names resolve to modifier edges (which
/// arrive via `flagsChanged`); everything else to a virtual key code. Extend as new keys
/// are bound.
enum KeyName {
    private static let codes: [String: UInt16] = [
        "b": 11, "t": 17, "x": 7, "z": 6, "f": 3, "n": 45,
        "minus": 27, "slash": 44, "quote": 39,
        "leftBracket": 33, "rightBracket": 30, "backslash": 42,
        "return": 36, "tab": 48, "backspace": 51, "escape": 53,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28,
    ]

    private static let modifiers: [String: NSEvent.ModifierFlags] = [
        "shift": .shift, "command": .command, "control": .control, "option": .option,
    ]

    static func keyID(for name: String) -> KeyID? {
        if let mod = modifiers[name] { return .modifier(mod) }
        if let code = codes[name] { return .code(code) }
        return nil
    }
}

// MARK: - Builder

enum KeyboardConfig {
    /// Build the layer stack from the keymap data. Each command's behavior comes from
    /// `handlers` (by id) and its metadata from the data's `commands` block; the two are
    /// merged here into the resolved `KeyCommand`s the layers bind. A layer's `capture` id is
    /// resolved against `captureHandlers` instead. Unknown ids/keys are skipped with a log line.
    static func buildStack(handlers: [String: (WindowController) -> Void],
                           captureHandlers: [String: (WindowController, KeyID) -> Void] = [:]) -> LayerStack {
        let stack = LayerStack()
        guard let file = loadConfigFile() else {
            sessionLog("KeyboardConfig: no keymap found; leader keyboard disabled")
            return stack
        }
        if let ms = file.comboTerm { stack.comboTerm = TimeInterval(ms) / 1000 }

        // Merge metadata (data) with behavior (code) into resolved commands, keyed by id.
        var commands: [String: KeyCommand] = [:]
        for (id, handler) in handlers {
            let meta = file.commands?[id]
            commands[id] = KeyCommand(id: id,
                                      isNavigation: meta?.navigation ?? false,
                                      exitsCommandMode: meta?.exitsCommandMode ?? false,
                                      allowedWithSheet: meta?.allowedWithSheet ?? false,
                                      handler: handler)
        }
        for id in (file.commands ?? [:]).keys where handlers[id] == nil {
            sessionLog("KeyboardConfig: metadata for command '\(id)' has no registered handler, ignored")
        }

        for (name, cfg) in file.layers {
            let isBase = cfg.trigger?.type == "leader"

            // Parse combos first: their names become virtual keys the edge maps can bind, so
            // key-name resolution below prefers a combo name over the physical-key table.
            let combos = buildCombos(cfg.combos, layer: name)
            let comboNames = Set(combos.map { $0.name })

            var keydown: [KeyID: LayerAction] = [:]
            for (keyName, action) in cfg.keydown ?? [:] {
                guard let key = resolveKey(keyName, layer: name, comboNames: comboNames) else { continue }
                switch action {
                case .enterLayer(let target):
                    keydown[key] = .enterLayer(target)
                case .command(let id):
                    if let command = resolveCommand(id, keyName: keyName, layer: name, in: commands) {
                        keydown[key] = .command(command)
                    }
                }
            }

            let keypress = resolveMap(cfg.keypress, layer: name, comboNames: comboNames, in: commands)
            let keyup = resolveMap(cfg.keyup, layer: name, comboNames: comboNames, in: commands)

            var enter: KeyCommand?
            if let enterID = cfg.enter?.id {
                enter = resolveCommand(enterID, keyName: "enter", layer: name, in: commands)
            }

            var cancel: KeyCommand?
            if let cancelID = cfg.cancel?.id {
                cancel = resolveCommand(cancelID, keyName: "cancel", layer: name, in: commands)
            }

            var capture: KeyCaptureCommand?
            if let captureID = cfg.capture?.id {
                if let handler = captureHandlers[captureID] {
                    capture = KeyCaptureCommand(id: captureID, handler: handler)
                } else {
                    sessionLog("KeyboardConfig: layer '\(name)' — unknown capture command '\(captureID)', skipped")
                }
            }

            let layer = KeyLayer(name: name, isBase: isBase,
                                 trigger: isBase ? .leader : .onDemand,
                                 keydown: keydown, keypress: keypress, keyup: keyup, enter: enter, cancel: cancel,
                                 combos: combos, capture: capture)
            if isBase { stack.setBase(layer) } else { stack.register(layer) }
            sessionLog("KeyboardConfig: built layer '\(name)' (press \(keypress.count), down \(keydown.count), up \(keyup.count), combos \(combos.count))")
        }
        return stack
    }

    /// Resolve each combo's physical key names into a `ComboDef`. A chord needs ≥2 known keys;
    /// one with an unknown name or too few keys is dropped with a log line.
    private static func buildCombos(_ configs: [ComboConfig]?, layer: String) -> [ComboDef] {
        var out: [ComboDef] = []
        for combo in configs ?? [] {
            let keys = combo.keys.compactMap { KeyName.keyID(for: $0) }
            guard keys.count == combo.keys.count, keys.count >= 2 else {
                sessionLog("KeyboardConfig: layer '\(layer)' — combo '\(combo.name)' has unknown or too few keys, skipped")
                continue
            }
            out.append(ComboDef(name: combo.name, keys: Set(keys)))
        }
        return out
    }

    private static func resolveMap(_ map: [String: CommandRef]?, layer: String,
                                   comboNames: Set<String>,
                                   in commands: [String: KeyCommand]) -> [KeyID: KeyCommand] {
        var out: [KeyID: KeyCommand] = [:]
        for (keyName, ref) in map ?? [:] {
            guard let key = resolveKey(keyName, layer: layer, comboNames: comboNames) else { continue }
            if let command = resolveCommand(ref.id, keyName: keyName, layer: layer, in: commands) {
                out[key] = command
            }
        }
        return out
    }

    private static func resolveKey(_ keyName: String, layer: String,
                                   comboNames: Set<String>) -> KeyID? {
        if comboNames.contains(keyName) { return .combo(keyName) }
        guard let key = KeyName.keyID(for: keyName) else {
            sessionLog("KeyboardConfig: layer '\(layer)' — unknown key '\(keyName)', skipped")
            return nil
        }
        return key
    }

    private static func resolveCommand(_ id: String, keyName: String, layer: String,
                                       in commands: [String: KeyCommand]) -> KeyCommand? {
        guard let command = commands[id] else {
            sessionLog("KeyboardConfig: layer '\(layer)' — unknown command '\(id)' for '\(keyName)', skipped")
            return nil
        }
        return command
    }

    // MARK: - Loading

    /// Prefer a user override at `~/.deepscape/keyboard.json`, else the bundled keymap.
    private static func loadConfigFile() -> KeyboardConfigFile? {
        let userURL = AppEnvironment.supportFile("keyboard.json")
        if let file = decode(userURL) {
            sessionLog("KeyboardConfig: loaded user keymap from ~/.deepscape/keyboard.json")
            return file
        }
        guard let bundledURL = Bundle.main.resourceURL?
            .appendingPathComponent("resources/keyboard/keyboard.json") else { return nil }
        return decode(bundledURL)
    }

    private static func decode(_ url: URL) -> KeyboardConfigFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(KeyboardConfigFile.self, from: data)
        } catch {
            sessionLog("KeyboardConfig: failed to parse \(url.lastPathComponent): \(error)")
            return nil
        }
    }
}
