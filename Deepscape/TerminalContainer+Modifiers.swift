//
//  TerminalContainer+Modifiers.swift
//  Deepscape
//
//  Modifier-key press/release events for the terminal surface. Ported from Ghostty.app's
//  `SurfaceView.flagsChanged` (macos/Sources/Ghostty/Surface View/SurfaceView_AppKit.swift,
//  MIT License, Copyright (c) 2024 Mitchell Hashimoto, Ghostty contributors).
//

import Cocoa
import GhosttyKit

extension TerminalContainer {
    /// AppKit reports every modifier change as one `flagsChanged` event, without saying
    /// whether it was a press or a release. It is a press only when the modifier owned by
    /// the changed key is still set, and — for a right-side key — only when that side's
    /// device bit is set. Otherwise releasing one modifier while another stays held (Cmd up
    /// with Shift down, or right Shift up with left Shift down) would reach programs that
    /// track modifier events (kitty keyboard protocol) as a press that never ends.
    override func flagsChanged(with event: NSEvent) {
        guard let surface else { return }

        let mod: UInt32
        switch event.keyCode {
        case 0x39:       mod = GHOSTTY_MODS_CAPS.rawValue
        case 0x38, 0x3C: mod = GHOSTTY_MODS_SHIFT.rawValue
        case 0x3B, 0x3E: mod = GHOSTTY_MODS_CTRL.rawValue
        case 0x3A, 0x3D: mod = GHOSTTY_MODS_ALT.rawValue
        case 0x37, 0x36: mod = GHOSTTY_MODS_SUPER.rawValue
        default: return
        }

        let mods = Self.ghosttyMods(event.modifierFlags)
        var action = GHOSTTY_ACTION_RELEASE
        if mods.rawValue & mod != 0 {
            // The modifier is still held, but possibly only by the other side's key.
            let sidePressed: Bool
            switch event.keyCode {
            case 0x3C: sidePressed = event.modifierFlags.rawValue & UInt(NX_DEVICERSHIFTKEYMASK) != 0
            case 0x3E: sidePressed = event.modifierFlags.rawValue & UInt(NX_DEVICERCTLKEYMASK) != 0
            case 0x3D: sidePressed = event.modifierFlags.rawValue & UInt(NX_DEVICERALTKEYMASK) != 0
            case 0x36: sidePressed = event.modifierFlags.rawValue & UInt(NX_DEVICERCMDKEYMASK) != 0
            default:   sidePressed = true
            }
            if sidePressed { action = GHOSTTY_ACTION_PRESS }
        }

        var keyEvent = ghostty_input_key_s()
        keyEvent.action = action
        keyEvent.mods = mods
        keyEvent.keycode = UInt32(event.keyCode)
        _ = ghostty_surface_key(surface, keyEvent)
    }
}
