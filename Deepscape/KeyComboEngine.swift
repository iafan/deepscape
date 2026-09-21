//
//  KeyComboEngine.swift
//  Deepscape
//
//  Chord recognition sitting in front of the layer dispatch. A combo is a set of physical keys
//  pressed together within the combo term; it resolves to one virtual `KeyID.combo(name)` that
//  flows through the layer stack and `LeaderKeyManager`'s dispatch exactly like a physical key —
//  keydown + keypress on recognition, keyup when the chord breaks (its first member released).
//
//  Only `.code` keys chord here; modifiers keep their own layer-entry path (they arrive via
//  `flagsChanged`, never this engine). A key whose individual press is absorbed into a chord has
//  its release absorbed too, so no stray individual edge leaks out for a key that "became" a
//  chord. See `KeyLayer` (`ComboDef`, the virtual `KeyID.combo`) and `KeyboardConfig` (the data).
//

import AppKit

final class KeyComboEngine {
    /// The active combo set (walked from the layer stack) and the term, queried live so the
    /// engine follows layer pushes/pops without caching a stale keymap.
    private let activeCombos: () -> [ComboDef]
    private let term: () -> TimeInterval
    /// Resolved-edge sinks: a recognized chord, or a flushed individual tap, is handed to the
    /// same dispatch `LeaderKeyManager` uses for physical keys.
    private let dispatchDown: (KeyID, Bool) -> Void
    private let dispatchUp: (KeyID) -> Void

    init(activeCombos: @escaping () -> [ComboDef],
         term: @escaping () -> TimeInterval,
         dispatchDown: @escaping (KeyID, Bool) -> Void,
         dispatchUp: @escaping (KeyID) -> Void) {
        self.activeCombos = activeCombos
        self.term = term
        self.dispatchDown = dispatchDown
        self.dispatchUp = dispatchUp
    }

    /// A combo-member key pressed but not yet resolved to a chord or an individual tap. Carries
    /// the leader-held flag from its press, so a later flush dispatches it with the right
    /// end-of-gesture semantics.
    private struct Pending {
        let key: KeyID
        let leaderHeld: Bool
    }
    /// Members awaiting resolution within the term window, in press order.
    private var pending: [Pending] = []
    /// Combo-member keys physically down that belong to a fired chord — still available to
    /// complete a further chord (hold up, tap left → up-left; then tap right → up-right).
    private var comboHeld: Set<KeyID> = []
    /// Chords currently fired (their members held). Kept so a member release fires the chord's
    /// virtual keyup and re-arms it for a later press.
    private var firedCombos: [ComboDef] = []
    /// Bumped whenever the buffer resolves, so a stale scheduled flush no-ops.
    private var termGeneration = 0

    // MARK: - Physical edges (from LeaderKeyManager)

    func keyDown(_ key: KeyID, leaderHeld: Bool) {
        guard memberKeys().contains(key) else {
            // Non-combo key: buffered members can't grow into a chord past it, so flush first
            // (preserving press order), then dispatch this key.
            flushPending()
            dispatchDown(key, leaderHeld)
            return
        }
        pending.append(Pending(key: key, leaderHeld: leaderHeld))
        resolvePending(leaderHeld: leaderHeld)
    }

    func keyUp(_ key: KeyID) {
        if pending.contains(where: { $0.key == key }) {
            // Released before it resolved: emit the buffered taps (this key's own down among
            // them, in order), then this key's up.
            flushPending()
            dispatchUp(key)
            return
        }
        if comboHeld.contains(key) {
            comboHeld.remove(key)
            // The chord breaks on its first member release: fire the virtual keyup and drop the
            // chord so a later re-press can fire it again. The absorbed individual up is
            // swallowed here — its individual down was never emitted.
            for combo in firedCombos where combo.keys.contains(key) {
                dispatchUp(.combo(combo.name))
            }
            firedCombos.removeAll { $0.keys.contains(key) }
            return
        }
        dispatchUp(key)
    }

    /// Leader mode ending: abandon any in-flight chord (mirrors `LayerStack.tearDownAll`
    /// discarding a gesture in flight). Buffered taps are dropped undispatched.
    func reset() {
        pending.removeAll()
        comboHeld.removeAll()
        firedCombos.removeAll()
        termGeneration &+= 1
    }

    // MARK: - Resolution

    private func memberKeys() -> Set<KeyID> {
        var out: Set<KeyID> = []
        for combo in activeCombos() { out.formUnion(combo.keys) }
        return out
    }

    /// Fire a chord that's fully covered by the held + buffered keys, else keep waiting under
    /// the term timer for the buffered keys to complete one (or expire into individual taps).
    private func resolvePending(leaderHeld: Bool) {
        let pendingKeys = Set(pending.map { $0.key })
        let available = comboHeld.union(pendingKeys)
        for combo in activeCombos()
        // Not already fired, fully covered, and using at least one freshly-buffered key — so we
        // never re-fire a chord purely from keys already held.
        where !firedCombos.contains(where: { $0.keys == combo.keys })
            && combo.keys.isSubset(of: available)
            && !combo.keys.isDisjoint(with: pendingKeys) {
            fire(combo, leaderHeld: leaderHeld)
            return
        }
        armTerm()
    }

    private func fire(_ combo: ComboDef, leaderHeld: Bool) {
        pending.removeAll { combo.keys.contains($0.key) }
        comboHeld.formUnion(combo.keys)
        firedCombos.append(combo)
        termGeneration &+= 1   // this chord consumed those buffered keys; cancel any pending flush
        sessionLog("KeyComboEngine: fired combo '\(combo.name)'")
        dispatchDown(.combo(combo.name), leaderHeld)
        // A leftover buffered key (a different chord attempt) keeps waiting on its own timer.
        if !pending.isEmpty { armTerm() }
    }

    private func armTerm() {
        termGeneration &+= 1
        let generation = termGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + term()) { [weak self] in
            guard let self, self.termGeneration == generation else { return }
            self.flushPending()
        }
    }

    /// Emit every buffered member as an individual tap (down edge) in press order — the chord
    /// didn't form. Each stays physically held as itself; its later release passes straight
    /// through `keyUp` as an ordinary individual key-up.
    private func flushPending() {
        guard !pending.isEmpty else { return }
        let taps = pending
        pending.removeAll()
        termGeneration &+= 1
        for tap in taps { dispatchDown(tap.key, tap.leaderHeld) }
    }
}
