//
//  NewTabHostView.swift
//  Deepscape
//
//  A blank (`.new`) tab's registered surface view: its Browser / Terminal chooser
//  (`StartPane`) as the card, with no content. Hosting the chooser here, like a launch card
//  (see `SurfaceHostView`), makes the blank tab a keyboard-focus stop — Tab reaches it and
//  its pane follows — and its keys (`b`, `t`, ⌘O, ⌘V) are handled by the view holding that
//  focus.
//

import AppKit
import SwiftUI

/// What the user picked on a blank tab's chooser.
enum NewTabChoice {
    case browser
    case terminal
    /// Load a saved layout file into the tab (⌘O).
    case loadLayout
    /// Paste a layout from the clipboard into the tab (⌘V).
    case pasteLayout
}

final class NewTabHostView: SurfaceHostView {
    /// Show the chooser. `privacyMode` marks a privacy window's chooser; `onChoose` carries out
    /// a pick — a click on a kind or its key.
    func showChooser(privacyMode: Bool, onChoose: @escaping (NewTabChoice) -> Void) {
        let onKey: (NSEvent) -> Bool = { event in
            guard let choice = Self.choice(for: event) else { return false }
            onChoose(choice)
            return true
        }
        showCard(onActivate: nil, onKey: onKey) { theme, _ in
            AnyView(StartPane(bgColor: theme.bg, fgColor: theme.fg, privacyMode: privacyMode,
                              colorScheme: theme.scheme,
                              onBrowser: { onChoose(.browser) },
                              onTerminal: { onChoose(.terminal) }))
        }
    }

    /// The chooser's keys: `b` / `t` pick a kind, ⌘O / ⌘V load or paste a layout.
    private static func choice(for event: NSEvent) -> NewTabChoice? {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        switch (modifiers, event.charactersIgnoringModifiers?.lowercased()) {
        case ([], "b"): return .browser
        case ([], "t"): return .terminal
        case (.command, "o"): return .loadLayout
        case (.command, "v"): return .pasteLayout
        default: return nil
        }
    }
}
