//
//  TerminalHintController.swift
//  Deepscape
//
//  Keyboard hint navigation for a terminal (leader `n`), one per terminal tab, owned by its
//  `TerminalHostView`. The browser's counterpart is `HintNavigationController`; both are driven
//  through `HintNavigating` by `LeaderKeyManager+HintNavigation`.
//
//    - On `enter` it asks libghostty for the links on screen (`TerminalLinkSnapshot`), keeps the
//      ones a click could open (`TerminalContainer.target(of:)` — a path naming no file is
//      dropped), labels them (`HintLabels`) and draws the badges (`HintBadgesView`) on the host,
//      since the terminal itself is layer-hosting and can't hold subviews.
//    - Typed letters filter the labels natively; once one remains, its link opens as a click
//      would (`TerminalContainer.open`), or with the alternate action (Shift) its address is
//      copied instead.
//    - When the viewport moves (scrolling, new output, a resize) the badges hide and, once it
//      stills, the links are collected and labelled afresh — mirrors the browser's `handleMotion`.
//      Each label holds the target captured when it was drawn, so a label that output has
//      shifted away from its text still opens what it was drawn on.
//

import AppKit
import SwiftUI

final class TerminalHintController: HintNavigating {
    var onActivate: (() -> Void)?
    /// Unused: a terminal's alternate action copies the link's address, which needs no window.
    var onOpenInNewTab: ((URL) -> Void)?

    private weak var host: TerminalHostView?
    private var overlay: HintBadgesHostingView?

    /// The labelled targets, in the order of `badges`.
    private var targets: [(label: String, target: TerminalLinkTarget)] = []
    private var badges: [HintBadge] = []
    /// True while hints are live (between a successful `enter` and an `exit`/activation).
    private var active = false
    private var buffer = ""
    /// Pending "viewport stilled" recompute.
    private var settleTimer: Timer?

    /// Quiet period after the viewport last moved before hints are recomputed; matches
    /// `HintNavigationController.stillInterval`.
    private static let stillInterval: TimeInterval = 0.2

    init(host: TerminalHostView) {
        self.host = host
    }

    // MARK: - HintNavigating

    func enter(completion: @escaping (Int) -> Void) {
        active = true
        let count = recompute()
        if count == 0 { endSession() }
        completion(count)
    }

    func type(_ letter: String, alternate: Bool) {
        guard active else { return }
        let candidate = buffer + letter
        let matches = targets.filter { $0.label.hasPrefix(candidate) }
        // A letter that matches no label is ignored, leaving the typed letters as they were.
        guard !matches.isEmpty else { return }
        buffer = candidate
        guard matches.count == 1, let terminal = host?.terminal else {
            render()
            return
        }
        let target = matches[0].target
        endSession()
        onActivate?()
        if alternate {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(target.copyText, forType: .string)
        } else {
            terminal.open(target)
        }
    }

    func backspace() {
        guard active, !buffer.isEmpty else { return }
        buffer.removeLast()
        render()
    }

    func exit() {
        endSession()
    }

    // MARK: - Viewport changes

    /// The terminal's viewport moved or resized: hide the badges at once (and drop the typed
    /// letters, as the labels are about to be regenerated), then relabel once it stills.
    func viewportDidChange() {
        guard active else { return }
        buffer = ""
        targets = []
        badges = []
        render()
        settleTimer?.invalidate()
        settleTimer = Timer.scheduledTimer(withTimeInterval: Self.stillInterval, repeats: false) { [weak self] _ in
            guard let self, self.active else { return }
            self.settleTimer = nil
            self.recompute()
        }
    }

    // MARK: - Private

    /// Collect the links on screen, label the openable ones and draw them. Returns how many
    /// were labelled.
    @discardableResult
    private func recompute() -> Int {
        buffer = ""
        guard let terminal = host?.terminal, let surface = terminal.surface else {
            targets = []
            badges = []
            render()
            return 0
        }
        let snapshot = TerminalLinkSnapshot.collect(from: surface)
        let openable = snapshot.links.compactMap { link in
            terminal.target(of: link).map { (link, $0) }
        }
        let labels = HintLabels.generate(openable.count)
        targets = zip(labels, openable).map { (label: $0, target: $1.1) }
        badges = zip(labels, openable).enumerated().map { i, pair in
            HintBadge(id: i, label: pair.0, anchor: snapshot.topLeft(of: pair.1.0))
        }
        render()
        return targets.count
    }

    /// Reset the session and remove the badges. Shared by `exit`, activation and an empty `enter`.
    private func endSession() {
        active = false
        buffer = ""
        targets = []
        badges = []
        settleTimer?.invalidate()
        settleTimer = nil
        render()
    }

    /// Show the badges matching the typed letters, or remove the overlay when there are none.
    private func render() {
        guard let host, !badges.isEmpty else {
            overlay?.removeFromSuperview()
            overlay = nil
            return
        }
        let view = HintBadgesView(badges: badges, typed: buffer, style: style(for: host))
        if let overlay {
            overlay.rootView = view
        } else {
            let overlay = HintBadgesHostingView(rootView: view)
            // Badges are placed in the terminal's own coordinates; the window's title-bar safe
            // area would push every one of them down by its height.
            overlay.safeAreaRegions = []
            overlay.frame = host.bounds
            host.addSubview(overlay)   // above the terminal and its status bubble
            self.overlay = overlay
        }
    }

    /// The browser badges' look (`HintNavigationController.badgeStyleJSON`): find-match colors
    /// for the host's appearance and the regular UI font, bold, at 0.75× its size.
    private func style(for host: NSView) -> HintBadgeStyle {
        let colors = MatchColors(for: host)
        let store = SettingsStore.shared
        let size = max(1, (Double(store.integer(forKey: "typography.fontSizeRegular")) * 0.75).rounded())
        return HintBadgeStyle(
            background: RGBAColor(hex: colors.bg)?.color ?? .yellow,
            foreground: RGBAColor(hex: colors.fg)?.color ?? .black,
            font: ThemeFont.resolve(stack: store.string(forKey: "typography.fontRegular"),
                                    size: CGFloat(size), weight: .bold, design: .default))
    }
}

/// Hosts the badges without taking mouse events, so the terminal beneath stays clickable.
private final class HintBadgesHostingView: NSHostingView<HintBadgesView> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
