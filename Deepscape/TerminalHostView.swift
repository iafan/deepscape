//
//  TerminalHostView.swift
//  Deepscape
//
//  A terminal tab's registered surface view: the Ghostty terminal (`TerminalContainer`) as
//  its content and, while a manual command waits to be run, its "click to run" card
//  (`RunCard`) on top. The terminal can't carry the card itself — Ghostty makes it a
//  layer-hosting view, which AppKit doesn't let hold subviews — so the host holds both
//  (see `SurfaceHostView`).
//

import AppKit
import SwiftUI

final class TerminalHostView: SurfaceHostView {
    let terminal = TerminalContainer(frame: .zero)

    /// The manual command waiting behind the card — nil for an interactive shell or an
    /// autorun command, which start on their own and never show it.
    private var manualCommand: String?

    override init() {
        super.init()
        setContent(terminal)
        terminal.onRunningChanged = { [weak self] _ in self?.syncCard() }
        // On process exit an interactive shell or autorun command restarts; a manual command
        // tears down, which brings its card back (via onRunningChanged).
        terminal.onSurfaceClosed = { [weak self] in
            guard let self else { return }
            terminal.destroySurface()
            if manualCommand == nil { terminal.start() }
        }
    }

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

    /// Match the tab's content theme. The terminal ignores NSAppearance — its colors come from
    /// a per-surface Ghostty config — so the variant is pushed down explicitly; the card follows
    /// the host's appearance on its own.
    func applyTheme(_ style: String) {
        terminal.applyTheme(style)
    }

    /// Show the card exactly while a manual command has no live surface.
    private func syncCard() {
        guard let command = manualCommand, !terminal.hasSurface else {
            hideCard()
            return
        }
        showCard(onActivate: { [weak self] in self?.run() }) { theme, activate in
            AnyView(RunCard(command: command, bgColor: theme.bg, fgColor: theme.fg, onRun: activate))
        }
    }
}
