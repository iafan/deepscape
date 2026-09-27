//
//  KeyLayer.swift
//  Deepscape
//
//  A QMK-style layer system for the keyboard. Layers are keyed by name and form a stack: the
//  base layer (leader mode) sits at the bottom, on-demand layers push on top. Key lookup walks
//  the active stack top-down and falls through layers that don't bind the key — QMK transparency
//  — so a held-shift layer can rebind only the arrows while every other leader key still
//  resolves below it.
//
//  A layer is entered in one of two ways:
//    - HOLD (momentary, QMK's `MO`): a `keydown` `enterLayer` action pushes the layer while its
//      key is held; releasing the key exits it (see `enterLayer` / `layerEntered(by:)`). The
//      `shift` resize layer works this way.
//    - TAP-PERSIST: `pushPersistentLayer` pushes a layer that stays until the whole stack is
//      torn down (leader mode ending), not until a key is released — for a layer entered by a
//      tap, not a hold. `popTopOnDemand` ends it cleanly instead. Hint navigation's `n` uses this.
//
//  A layer may also install a `capture` handler, which makes it MODAL: instead of falling
//  through, it owns every key edge that reaches it — its own bindings resolve, and anything
//  unbound goes to the capture (the one way to act on *which* key was pressed) rather than to
//  the layers beneath. See `topCapture`. Hint navigation forwards typed letters this way.
//
//  Each layer binds actions on three edges — `keypress` (tap), `keydown` (press edge, used to
//  enter a held layer), and `keyup` (release edge) — plus an optional `cancel` for the one
//  ending a key edge can't express: the layer torn down from below (leader mode dismissed while
//  the entering key is still held). A held key's `keyup`/`cancel` resolve on the layer it
//  entered, because that layer is still on top at the moment of release.
//
//  The mechanism here knows nothing about leader mode or resizing: `LeaderKeyManager` drives the
//  base layer and feeds it key edges; feature extensions register the commands (and capture
//  handlers) a layer references. See `KeyCommand` for behavior and `KeyboardConfig` for the data.
//

import AppKit

/// A key identity a layer can bind: a physical virtual-key code, or a modifier (whose
/// press/release edges arrive via `flagsChanged`, treated as a synthetic key). `nonisolated`
/// so its `Hashable` conformance is usable off the main actor (it holds only primitives),
/// letting it key the dictionaries in this file under default main-actor isolation.
nonisolated enum KeyID: Hashable {
    case code(UInt16)
    case modifier(UInt)   // NSEvent.ModifierFlags rawValue
    case combo(String)    // a virtual key produced by a recognized chord (see `ComboDef`)

    static func modifier(_ flags: NSEvent.ModifierFlags) -> KeyID { .modifier(flags.rawValue) }
}

/// A chord: a set of physical keys that, pressed together within the combo term, resolve to a
/// single virtual `KeyID.combo(name)`. That virtual key then flows through layer resolution and
/// `LeaderKeyManager`'s dispatch exactly like a physical key — keydown/keypress on recognition,
/// keyup when the chord breaks. Recognized by `KeyComboEngine`; bound by name in `keyboard.json`.
nonisolated struct ComboDef: Hashable {
    let name: String
    let keys: Set<KeyID>
}

/// What a `keydown` binding does: run a command, or enter another layer for as long as the
/// key is held.
enum LayerAction {
    case command(KeyCommand)
    case enterLayer(String)
}

/// When a layer's base is engaged. Only the base layer carries a trigger; every other layer
/// is reached by a `keydown` `enterLayer` action from the layer below it.
enum LayerTrigger {
    /// The base layer, owned by `LeaderKeyManager` (leader combo, sticky, Esc).
    case leader
    /// Reached only via an `enterLayer` action; never activated on its own.
    case onDemand
}

/// One layer: its per-edge keymaps plus the optional entry and teardown commands.
final class KeyLayer {
    let name: String
    let isBase: Bool
    let trigger: LayerTrigger
    let keydown: [KeyID: LayerAction]
    let keypress: [KeyID: KeyCommand]
    let keyup: [KeyID: KeyCommand]
    /// Run as the layer is pushed onto the stack — the gesture's setup, e.g. drawing the state
    /// its keys will act on before any of them is pressed.
    let enter: KeyCommand?
    /// Run when the layer is torn down *without* a clean key-release exit (leader mode
    /// dismissed while the entering key is held) — the gesture's "cancel".
    let cancel: KeyCommand?
    /// The chords this layer defines. Each resolves to a virtual `KeyID.combo(name)` the
    /// per-edge maps above can bind by name; recognition is `KeyComboEngine`'s job.
    let combos: [ComboDef]
    /// A catch-all for keys this layer doesn't bind. Installing one makes the layer *modal*:
    /// `LayerStack` resolves only within it and routes anything unbound here (see
    /// `topCapture`), instead of falling through to the layers below — so its owner receives
    /// every unmapped key. Used by hint navigation to forward typed letters to the page.
    let capture: KeyCaptureCommand?

    init(name: String, isBase: Bool, trigger: LayerTrigger,
         keydown: [KeyID: LayerAction] = [:], keypress: [KeyID: KeyCommand] = [:],
         keyup: [KeyID: KeyCommand] = [:], enter: KeyCommand? = nil, cancel: KeyCommand? = nil,
         combos: [ComboDef] = [], capture: KeyCaptureCommand? = nil) {
        self.name = name
        self.isBase = isBase
        self.trigger = trigger
        self.keydown = keydown
        self.keypress = keypress
        self.keyup = keyup
        self.enter = enter
        self.cancel = cancel
        self.combos = combos
        self.capture = capture
    }
}

/// The active-layer stack and key resolver. Owns no leader/gesture logic — it tracks which
/// layers are on (and which key entered each), resolves a key edge to the topmost binding,
/// and reports the `cancel` commands to run when layers are torn down. `LeaderKeyManager`
/// executes whatever it hands back.
final class LayerStack {
    private struct ActiveEntry {
        let layer: KeyLayer
        /// The key whose release cleanly exits this layer; nil for the base.
        let enteredBy: KeyID?
    }

    private var base: KeyLayer?
    private var layersByName: [String: KeyLayer] = [:]
    /// Base at index 0, most-recently-entered layer last. Resolution walks this back-to-front.
    private var active: [ActiveEntry] = []

    /// How near-simultaneous two key presses must be to read as a chord. Data-driven
    /// (`comboTerm` in `keyboard.json`); `KeyComboEngine` reads it live.
    var comboTerm: TimeInterval = 0.04

    func setBase(_ layer: KeyLayer) {
        base = layer
        layersByName[layer.name] = layer
    }

    func register(_ layer: KeyLayer) {
        layersByName[layer.name] = layer
    }

    var isBaseActive: Bool { active.first?.layer === base }

    // MARK: - Base lifecycle (driven by LeaderKeyManager)

    func activateBase() {
        guard let base else { return }
        active = [ActiveEntry(layer: base, enteredBy: nil)]
    }

    /// Tear the whole stack down, returning the `cancel` commands of the on-demand layers
    /// (top-first) so the caller can run them — the base has none. Used when leader mode is
    /// dismissed: any layer still up (its entering key held) is cancelled, not committed.
    func tearDownAll() -> [KeyCommand] {
        var cancels: [KeyCommand] = []
        for entry in active.reversed() where entry.layer !== base {
            if let cancel = entry.layer.cancel { cancels.append(cancel) }
        }
        active.removeAll()
        return cancels
    }

    // MARK: - Layer entry / exit

    /// Push a held layer, returning it so the caller can run its `enter` — nil when the name
    /// is unknown or the layer is already up.
    func enterLayer(_ name: String, enteredBy: KeyID) -> KeyLayer? {
        guard let layer = layersByName[name],
              !active.contains(where: { $0.layer === layer }) else { return nil }
        active.append(ActiveEntry(layer: layer, enteredBy: enteredBy))
        return layer
    }

    /// Switch into an on-demand layer that stays until the whole stack is torn down (leader
    /// mode ending), rather than until a key is released — for a layer entered by a *tap*, not
    /// a hold (hint navigation's `n`). Its `cancel` still runs on `tearDownAll`, like any
    /// on-demand layer's; `popTopOnDemand` ends it cleanly instead. `enteredBy` is nil, so no
    /// keyup can exit it. Returns the pushed layer, like `enterLayer`.
    func pushPersistentLayer(_ name: String) -> KeyLayer? {
        guard let layer = layersByName[name],
              !active.contains(where: { $0.layer === layer }) else { return nil }
        active.append(ActiveEntry(layer: layer, enteredBy: nil))
        return layer
    }

    /// Pop the topmost on-demand layer back toward the base *without* running its `cancel` —
    /// the clean end of a tap-entered gesture (hint navigation, after a target is clicked).
    func popTopOnDemand() {
        guard let top = active.last, top.layer !== base else { return }
        active.removeLast()
    }

    /// The topmost active on-demand layer entered by `key`, if any — the layer whose clean
    /// exit `key`'s release triggers.
    func layerEntered(by key: KeyID) -> KeyLayer? {
        active.last(where: { $0.enteredBy == key })?.layer
    }

    /// Pop `layer` (a clean exit — no `cancel`). No-op if it isn't the topmost on-demand
    /// layer, to keep the stack well-formed.
    func exitLayer(_ layer: KeyLayer) {
        guard active.last?.layer === layer, layer !== base else { return }
        active.removeLast()
    }

    // MARK: - Resolution (topmost active layer that binds the key wins; else fall through)

    func resolveKeyDown(_ key: KeyID) -> LayerAction? {
        for entry in active.reversed() {
            if let action = entry.layer.keydown[key] { return action }
        }
        return nil
    }

    func resolveKeyPress(_ key: KeyID) -> KeyCommand? {
        for entry in active.reversed() {
            if let command = entry.layer.keypress[key] { return command }
        }
        return nil
    }

    func resolveKeyUp(_ key: KeyID) -> KeyCommand? {
        for entry in active.reversed() {
            if let command = entry.layer.keyup[key] { return command }
        }
        return nil
    }

    // MARK: - Modal (capture) resolution — top layer only, no fall-through

    /// The capture handler of the topmost active layer, if it installs one. When present, the
    /// layer is modal: `LeaderKeyManager` resolves keydown/keypress *within this layer only*
    /// (`topKeyDown`/`topKeyPress`) and routes anything unbound to this capture, never falling
    /// through to the layers beneath — so leader shortcuts are shadowed while it's up.
    func topCapture() -> KeyCaptureCommand? { active.last?.layer.capture }

    /// The topmost layer's own `keydown` binding for `key` (no fall-through). See `topCapture`.
    func topKeyDown(_ key: KeyID) -> LayerAction? { active.last?.layer.keydown[key] }

    /// The topmost layer's own `keypress` binding for `key` (no fall-through). See `topCapture`.
    func topKeyPress(_ key: KeyID) -> KeyCommand? { active.last?.layer.keypress[key] }

    /// The chords the active layers define, gathered top-down so a higher layer's combo wins
    /// over a lower one's with the same key set — mirroring how `resolveKeyPress` walks the
    /// stack. `KeyComboEngine` recognizes against this set.
    func activeCombos() -> [ComboDef] {
        var out: [ComboDef] = []
        var seen: Set<Set<KeyID>> = []
        for entry in active.reversed() {
            for combo in entry.layer.combos where seen.insert(combo.keys).inserted {
                out.append(combo)
            }
        }
        return out
    }
}
