//
//  NewTabHostView.swift
//  Deepscape
//
//  A blank (`.new`) tab's registered surface view: its Browser / Terminal / App selector
//  (`TabTypeSelector`) as the card, with no content. Hosting the selector here, like a launch card
//  (see `SurfaceHostView`), makes the blank tab a keyboard-focus stop — Tab reaches it and
//  its pane follows — and its keys (`b`, `t`, `a`, ⌘O, ⌘V) are handled by the view holding
//  that focus.
//

import AppKit
import SwiftUI

/// What the user picked on a blank tab's selector.
enum NewTabChoice {
    case browser
    case terminal
    /// An installed plugin app, by name.
    case app(String)
    /// Load a saved layout file into the tab (⌘O).
    case loadLayout
    /// Open what's on the clipboard in the tab: a URL, a file, a layout or text to search for (⌘V).
    case paste
}

final class NewTabHostView: SurfaceHostView {
    private var appSearch: AppSearchModel?

    /// Show the selector. `privacyMode` marks a privacy window's selector; `installedApps` lists
    /// what its app search finds; `onChoose` carries out a pick — a click on a kind or its key,
    /// or an app picked in the search.
    func showTabTypeSelector(privacyMode: Bool, installedApps: @escaping () -> [String],
                             onChoose: @escaping (NewTabChoice) -> Void) {
        let search = AppSearchModel(loadApps: installedApps)
        appSearch = search
        let onKey: (NSEvent) -> Bool = { event in
            if Self.opensAppSearch(event) {
                search.open()
                return true
            }
            guard let choice = Self.choice(for: event) else { return false }
            onChoose(choice)
            return true
        }
        showCard(onActivate: nil, onKey: onKey) { [weak self] theme, _ in
            AnyView(TabTypeSelector(bgColor: theme.bg, fgColor: theme.fg, privacyMode: privacyMode,
                                    appSearch: search,
                                    onBrowser: { onChoose(.browser) },
                                    onTerminal: { onChoose(.terminal) },
                                    onOpenApp: { onChoose(.app($0)) },
                                    onCancelSearch: { self?.cancelAppSearch() }))
        }
    }

    /// Close the app search and take keyboard focus back from its field, so the selector's keys
    /// work again. Focus moves a turn later, once the field's own key handling has returned.
    private func cancelAppSearch() {
        appSearch?.close()
        DispatchQueue.main.async { [weak self] in self?.focusContent() }
    }

    // A tab switched away while searching comes back with its buttons.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { appSearch?.close() }
    }

    private static func opensAppSearch(_ event: NSEvent) -> Bool {
        event.modifierFlags.isDisjoint(with: [.command, .control, .option])
            && event.charactersIgnoringModifiers?.lowercased() == "a"
    }

    /// The selector's keys: `b` / `t` pick a kind, ⌘O loads a layout, ⌘V opens what's on
    /// the clipboard.
    private static func choice(for event: NSEvent) -> NewTabChoice? {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        switch (modifiers, event.charactersIgnoringModifiers?.lowercased()) {
        case ([], "b"): return .browser
        case ([], "t"): return .terminal
        case (.command, "o"): return .loadLayout
        case (.command, "v"): return .paste
        default: return nil
        }
    }
}
