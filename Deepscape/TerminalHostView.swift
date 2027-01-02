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

    /// The command, or the typing, waiting behind the card (`TerminalLaunchSpec.waitingText`) — nil
    /// for a terminal that starts on its own, which never shows it.
    private var manualCommand: String?
    /// Called as the user starts the waiting command, which approves it (`WindowController.approve`).
    var onRun: (() -> Void)?

    /// The address of a hovered link, bottom-left — the browser pane's status bar
    /// (`WebViewContainer`). It lives here rather than on the terminal, which can't hold
    /// subviews.
    private lazy var statusBubble = PaneStatusBubble(host: self)

    /// Keyboard hint navigation over the terminal's links (leader `n`). Its badges live here
    /// too, for the same reason as the status bubble.
    private(set) lazy var hintController = TerminalHintController(host: self)
    /// The size hints were last laid out at, so only a real resize relabels them.
    private var laidOutSize: NSSize = .zero

    override init() {
        super.init()
        setContent(terminal)
        terminal.onRunningChanged = { [weak self] running in
            self?.syncCard()
            if !running { self?.statusBubble.show(nil) }
        }
        terminal.onLinkHover = { [weak self] url in self?.showLinkHover(url) }
        terminal.onViewportChange = { [weak self] in self?.hintController.viewportDidChange() }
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
        manualCommand = spec.waitingText
        terminal.launch(spec)
        syncCard()
    }

    /// Replace the spec of a running terminal without restarting it — the counterpart of
    /// `launch` for a live surface. Its next start (the process exiting, or Reload) uses
    /// `spec`, and a manual command brings the card back on exit instead of restarting.
    func updateLaunchSpec(_ spec: TerminalLaunchSpec) {
        manualCommand = spec.waitingText
        terminal.updateLaunchSpec(spec)
    }

    /// Start the waiting manual command — the card's click, double-click, or Enter.
    func run() {
        guard !terminal.hasSurface else { return }
        terminal.start()
        onRun?()
    }

    /// Match the tab's content theme. The terminal ignores NSAppearance — its colors come from
    /// a per-surface Ghostty config — so the variant is pushed down explicitly; the card follows
    /// the host's appearance on its own.
    func applyTheme(_ style: String) {
        terminal.applyTheme(style)
    }

    override func layout() {
        super.layout()
        statusBubble.layout()
        if bounds.size != laidOutSize {
            laidOutSize = bounds.size
            hintController.viewportDidChange()
        }
    }

    /// Show a hovered link's address, under the same setting and display rules as a browser
    /// pane (`LinkHoverBridge`). The target of an OSC 8 hyperlink is whatever the program
    /// printed, so `linkURL` drops one that isn't a plausible address — which also can't be
    /// opened (see `openHyperlink`) — rather than show arbitrary text.
    private func showLinkHover(_ url: String?) {
        guard AppSettings.shared.showLinkURLOnHover.boolValue else {
            statusBubble.show(nil)
            return
        }
        let link = url.flatMap(LinkHoverBridge.linkURL)
        statusBubble.show(LinkHoverBridge.statusText(for: link))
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
