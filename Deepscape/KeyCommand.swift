//
//  KeyCommand.swift
//  Deepscape
//
//  The behavior half of the keyboard system. A `KeyCommand` is a named action registered
//  in Swift by feature code (the `LeaderKeyManager+<Feature>` extensions) and referenced
//  *by id* from the keymap data in `keyboard.json` — so the JSON owns which key on which
//  layer, and on which edge (press / down / up), runs which command, while the code owns
//  what the command does.
//
//  This mirrors how QMK keycodes and VS Code's keybindings.json reference commands by
//  name: data can't hold closures, so it holds ids that resolve against a code registry.
//

import AppKit

/// A resolved command: an id, its behavior, and its metadata. Feature code registers only
/// the id + handler (`LeaderKeyManager.registerCommand`); the metadata is declared once in
/// `keyboard.json`'s `commands` block and merged in by `KeyboardConfig.buildStack`, so the
/// data is the single source of truth for a command's flags.
///
/// - `isNavigation`: the command moves focus/selection but keeps leader mode's highlight
///   up (it isn't a one-shot that dismisses the overlay). Non-navigation commands hide the
///   highlight when invoked.
/// - `exitsCommandMode`: invoking it drops leader mode (e.g. opening a context menu).
struct KeyCommand {
    let id: String
    let isNavigation: Bool
    let exitsCommandMode: Bool
    let handler: (WindowController) -> Void

    init(id: String, isNavigation: Bool = false, exitsCommandMode: Bool = false,
         handler: @escaping (WindowController) -> Void) {
        self.id = id
        self.isNavigation = isNavigation
        self.exitsCommandMode = exitsCommandMode
        self.handler = handler
    }
}
