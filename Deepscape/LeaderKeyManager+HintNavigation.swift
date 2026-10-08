//
//  LeaderKeyManager+HintNavigation.swift
//  Deepscape
//
//  Keyboard hint navigation (leader `n`): the active surface paints letter labels on its targets,
//  and the letters typed next (leader key still held) are forwarded to it until a label is uniquely
//  matched and its target activated. Finding, painting and activating targets belong to the
//  surface's `HintNavigating` conformer (`HintNavigationController` for a browser tab,
//  `TerminalHintController` for a terminal). This side is only the leader-layer glue: the command
//  and capture handlers resolve the active surface's hint navigator and drive it, whatever kind of
//  surface it is. Mirrors the other
//  `LeaderKeyManager+<Feature>` extensions, each owning its own commands and logic.
//

import AppKit

extension LeaderKeyManager {
    func registerHintNavigationCommands() {
        // `n` on the leader layer: paint the hints, then switch into the modal `hint` layer so the
        // letters typed next are captured. A surface without hint navigation, or one with no
        // targets, is a no-op (the layer is popped straight back off).
        registerCommand("hint.enter") { [weak self] controller in
            guard let self,
                  AppSettings.shared.keyboardHintNavigation.boolValue,
                  let surfaceID = self.hintSurfaceID(in: controller),
                  let hint = self.hintController(for: controller) else { return }
            self.pushPersistentLayer(HintNavigation.layerName)
            // A click is the gesture's end: pop the hint layer back to the leader base. Leader mode
            // itself ends on its own terms (leader key released / Esc), like every other layer.
            hint.onActivate = { [weak self] in self?.popTopLayer() }
            // Shift held on the label-completing letter (the `hintShift` layer) picks the
            // surface's alternate action; for one that opens the link in a new tab, it's a
            // foreground tab next to the current one, inheriting its profile/inject scripts.
            hint.onOpenInNewTab = { [weak controller] url in
                controller?.openURLInNewTab(url, fromSurface: surfaceID, background: false)
            }
            hint.enter { [weak self] count in
                if count <= 0 { self?.popTopLayer() }   // nothing to hint anywhere
            }
        }

        // Backspace inside the hint layer: delete the last typed letter.
        registerCommand("hint.back") { [weak self] controller in
            self?.hintController(for: controller)?.backspace()
        }

        // `n` again inside the hint layer toggles the session back off: remove the labels and pop
        // to the leader base (leader mode itself stays up), so the key that opened hints on the
        // leader layer also closes them. Mirrors the click path's `popTopLayer`. `n` is safe as the
        // toggle key because it is not in `HintLabels.alphabet`, so it never labels a target.
        registerCommand("hint.toggleOff") { [weak self] controller in
            self?.hintController(for: controller)?.exit()
            self?.popTopLayer()
        }

        // The hint layer's `cancel`: end the session and remove the labels when leader mode ends
        // (Esc, leader key released).
        registerCommand("hint.exit") { [weak self] controller in
            self?.hintController(for: controller)?.exit()
        }

        // The hint layer's modal capture: every key the layer doesn't otherwise bind. A letter is
        // forwarded to the surface; anything else is ignored (swallowed, keeping the layer modal).
        // `hint.key.newTab` is the same forward from the momentary `hintShift` layer (shift held),
        // which stamps the keystroke so the target it completes takes the surface's alternate
        // action. Shift is modelled as a QMK-style hold-layer rather than a queried flag, so any
        // key could play this role.
        registerCapture("hint.key") { [weak self] controller, key in
            self?.forwardHintLetter(key, in: controller, alternate: false)
        }
        registerCapture("hint.key.newTab") { [weak self] controller, key in
            self?.forwardHintLetter(key, in: controller, alternate: true)
        }
    }

    /// Forward a captured key to the active surface's hint navigator as a typed letter, tagging it
    /// with whether the alternate-action layer is engaged. Non-letter keys are ignored (swallowed),
    /// keeping the hint layer modal. Shared by the plain and `hintShift` captures.
    private func forwardHintLetter(_ key: KeyID, in controller: WindowController, alternate: Bool) {
        guard case let .code(code) = key,
              let letter = Self.letter(forKeyCode: code) else { return }
        hintController(for: controller)?.type(letter, alternate: alternate)
    }

    // MARK: - Helpers

    /// The hint navigator of the surface hints act on (`hintSurfaceID`), if it offers hints.
    private func hintController(for controller: WindowController) -> (any HintNavigating)? {
        guard let surfaceID = hintSurfaceID(in: controller) else { return nil }
        return SurfaceRegistry.shared.hintController(forSurface: surfaceID)
    }

    /// The surface hints act on: the selected tab of the pane leader mode highlights
    /// (`currentPaneTarget`). The window's active group can be a container whose selected tab
    /// holds a split and has no surface of its own (`selectedSurfaceID` is nil) — the root group
    /// that `WindowController`'s fallbacks pick (`rootPane.allGroups.first`) when no pane is
    /// known; the highlight then falls on the window's first leaf pane, and hints follow it so
    /// they label the pane the user sees marked.
    private func hintSurfaceID(in controller: WindowController) -> UUID? {
        if let target = currentPaneTarget(), target.controller === controller,
           let surfaceID = target.group?.selectedTab?.surfaceID {
            return surfaceID
        }
        return controller.selectedSurfaceID
    }

    /// The lowercase letter a physical key types, for the hint alphabet. Derived from the keymap's
    /// own name→keycode table (`KeySpec.keyNameToCode`) so there are no keycode literals here —
    /// position-based, matching how every other leader binding resolves.
    private static let letterByKeyCode: [UInt16: String] = {
        var map: [UInt16: String] = [:]
        for (name, code) in KeySpec.keyNameToCode where name.count == 1 {
            if let scalar = name.unicodeScalars.first, ("a"..."z").contains(Character(scalar)) {
                map[UInt16(code)] = name
            }
        }
        return map
    }()

    private static func letter(forKeyCode code: UInt16) -> String? { letterByKeyCode[code] }
}
