//
//  LeaderKeyManager+HintNavigation.swift
//  Deepscape
//
//  Keyboard hint navigation (leader `n`): the active browser tab's frames paint letter labels on
//  their clickable targets, and the letters typed next (leader key still held) are forwarded to
//  the page until a label is uniquely matched and its target clicked. The DOM/overlay side lives
//  in the injected `window.__dsHints` script (HintNavigation); the cross-frame coordination lives
//  in the per-tab `HintNavigationController`. This side is only the leader-layer glue: the command
//  and capture handlers resolve the active tab's controller and drive it. Mirrors the other
//  `LeaderKeyManager+<Feature>` extensions, each owning its own commands and logic.
//

import AppKit

extension LeaderKeyManager {
    func registerHintNavigationCommands() {
        // `n` on the leader layer: paint the hints (across all frames), then switch into the modal
        // `hint` layer so the letters typed next are captured. A non-browser surface or a page with
        // no targets anywhere is a no-op (the layer is popped straight back off).
        registerCommand("hint.enter") { [weak self] controller in
            guard let self,
                  AppSettings.shared.keyboardHintNavigation.boolValue,
                  let hint = self.hintController(for: controller) else { return }
            self.pushPersistentLayer(HintNavigation.layerName)
            // A click is the gesture's end: pop the hint layer back to the leader base. Leader mode
            // itself ends on its own terms (leader key released / Esc), like every other layer.
            hint.onActivate = { [weak self] in self?.popTopLayer() }
            hint.enter { [weak self] count in
                if count <= 0 { self?.popTopLayer() }   // nothing to hint anywhere
            }
        }

        // Backspace inside the hint layer: delete the last typed letter.
        registerCommand("hint.back") { [weak self] controller in
            self?.hintController(for: controller)?.backspace()
        }

        // `n` again inside the hint layer toggles the session back off: tear down every frame's
        // overlay and pop to the leader base (leader mode itself stays up), so the key that opened
        // hints on the leader layer also closes them. Mirrors the click path's `popTopLayer`. `n` is
        // safe as the toggle key because it is not in the hint alphabet
        // (`HintNavigationController.hintStrings` uses `sadfjklewcmpgh`), so it never labels a target.
        registerCommand("hint.toggleOff") { [weak self] controller in
            self?.hintController(for: controller)?.exit()
            self?.popTopLayer()
        }

        // The hint layer's `cancel`: end the session and remove every frame's overlay when leader
        // mode ends (Esc, leader key released).
        registerCommand("hint.exit") { [weak self] controller in
            self?.hintController(for: controller)?.exit()
        }

        // The hint layer's modal capture: every key the layer doesn't otherwise bind. A letter is
        // forwarded to the controller; anything else is ignored (swallowed, keeping the layer modal).
        registerCapture("hint.key") { [weak self] controller, key in
            guard let self,
                  case let .code(code) = key,
                  let letter = Self.letter(forKeyCode: code) else { return }
            self.hintController(for: controller)?.type(letter)
        }
    }

    // MARK: - Helpers

    /// The hint-navigation controller of the controller's active tab, if it's a browser surface.
    private func hintController(for controller: WindowController) -> HintNavigationController? {
        guard let surfaceID = controller.selectedSurfaceID else { return nil }
        return SurfaceRegistry.shared.hintController(forSurface: surfaceID)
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
