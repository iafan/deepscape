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
/// - `allowedWithSheet`: the command runs while the target window has a sheet up. Others are
///   skipped then, since they act on the panes and tabs the sheet blocks (closing the group
///   whose tab an Edit… sheet is editing, say).
struct KeyCommand {
    let id: String
    let isNavigation: Bool
    let exitsCommandMode: Bool
    let allowedWithSheet: Bool
    let handler: (WindowController) -> Void

    init(id: String, isNavigation: Bool = false, exitsCommandMode: Bool = false,
         allowedWithSheet: Bool = false, handler: @escaping (WindowController) -> Void) {
        self.id = id
        self.isNavigation = isNavigation
        self.exitsCommandMode = exitsCommandMode
        self.allowedWithSheet = allowedWithSheet
        self.handler = handler
    }
}

/// A layer-level catch-all for keys the layer doesn't otherwise bind: unlike a `KeyCommand`
/// (parameterless), it's handed the pressed `KeyID`, so it can act on *which* key. Declared by
/// a layer's `capture` id in `keyboard.json` and registered by feature code
/// (`LeaderKeyManager.registerCapture`), exactly like a `KeyCommand`. A layer that installs one
/// is modal — it owns every key edge that reaches it (see `LayerStack.topCapture`), so the one
/// use, hint navigation's letter layer, can forward each typed letter to the page while
/// shadowing the leader shortcuts beneath it.
struct KeyCaptureCommand {
    let id: String
    let handler: (WindowController, KeyID) -> Void

    init(id: String, handler: @escaping (WindowController, KeyID) -> Void) {
        self.id = id
        self.handler = handler
    }
}
