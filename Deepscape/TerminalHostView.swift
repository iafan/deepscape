//
//  TerminalHostView.swift
//  Deepscape
//
//  A terminal tab's registered surface view: the Ghostty terminal (`TerminalContainer`)
//  and, while a manual command waits to be run, its "click to run" card (`RunCard`) on
//  top. The terminal can't carry the card itself — Ghostty makes it a layer-hosting view,
//  which AppKit doesn't let hold subviews — so this view owns both, as `WebViewContainer`
//  owns a page and its overlays. It is also the one place that decides where keyboard
//  focus goes inside the tab: the card while it shows, otherwise the terminal.
//

import AppKit
import SwiftUI

final class TerminalHostView: NSView {
    let terminal = TerminalContainer(frame: .zero)

    /// The manual command waiting behind the card — nil for an interactive shell or an
    /// autorun command, which start on their own and never show it.
    private var manualCommand: String?
    private var theme = ThemeContext(scheme: .dark)
    private var card: NSHostingView<RunCard>?

    // While the card shows, this view holds keyboard focus for it: Enter runs the command
    // (`keyDown`), and the focused view sits inside the tab's surface, where
    // `WindowController.firstResponderDidChange` can tell which pane it belongs to.
    override var acceptsFirstResponder: Bool { card != nil }
    override var isFlipped: Bool { true }
    // No intrinsic size and a direct `layout()`, as in `WebViewContainer`, so the terminal
    // never pushes size changes back up into SwiftUI.
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        addSubview(terminal)
        terminal.onRunningChanged = { [weak self] _ in self?.syncCard() }
        // On process exit an interactive shell or autorun command restarts; a manual command
        // tears down, which brings its card back (via onRunningChanged).
        terminal.onSurfaceClosed = { [weak self] in
            guard let self else { return }
            terminal.destroySurface()
            if manualCommand == nil { terminal.start() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        for subview in subviews {
            subview.frame = bounds
        }
    }

    // MARK: Lifecycle

    /// Prepare the terminal with `spec` (see `TerminalContainer.launch`). An interactive
    /// shell or autorun command starts now; a manual command waits behind the card.
    func launch(_ spec: TerminalLaunchSpec) {
        manualCommand = spec.autorun ? nil : spec.command
        terminal.launch(spec)
        syncCard()
    }

    /// Start the waiting manual command — the card's click, double-click, or Enter.
    func run() {
        guard !terminal.hasSurface else { return }
        terminal.start()
    }

    /// Match the tab's content theme: the terminal's Ghostty colors and the card's.
    func applyTheme(_ style: String) {
        terminal.applyTheme(style)
        let theme = ThemeContext(scheme: style == "light" ? .light : .dark)
        guard theme != self.theme else { return }
        self.theme = theme
        syncCard()
    }

    // MARK: Focus

    /// Give keyboard focus to the tab's content: the card while it shows, otherwise the
    /// terminal. The single entry point `TabViewStore.focusView` uses for a terminal tab.
    func focusContent() {
        window?.makeFirstResponder(card != nil ? self : terminal)
    }

    /// Whether the window's keyboard focus is somewhere inside this tab.
    private var holdsFocus: Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }
        return responder.isDescendant(of: self)
    }

    override func keyDown(with event: NSEvent) {
        // Return or keypad Enter runs the waiting command, matching the card's Enter badge.
        let isEnter = event.keyCode == 36 || event.keyCode == 76
        if card != nil, isEnter, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) {
            run()
            return
        }
        super.keyDown(with: event)
    }

    // MARK: Card

    /// Show the card exactly while a manual command has no live surface, keeping its
    /// command and colors current. When the card appears or goes, focus inside this tab
    /// moves with it (a started command's terminal takes over from the card, an exited
    /// one's card takes over from the terminal); focus elsewhere is left alone, so a
    /// background tab never pulls it away from the active pane.
    private func syncCard() {
        let hadFocus = holdsFocus
        if let command = manualCommand, !terminal.hasSurface {
            let view = RunCard(command: command, bgColor: theme.bg, fgColor: theme.fg,
                               onRun: { [weak self] in self?.run() })
            if let card {
                card.rootView = view
            } else {
                let hosting = NSHostingView(rootView: view)
                hosting.frame = bounds
                addSubview(hosting)
                card = hosting
            }
        } else {
            card?.removeFromSuperview()
            card = nil
        }
        if hadFocus { focusContent() }
    }
}
