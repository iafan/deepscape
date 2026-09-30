//
//  SurfaceHostView.swift
//  Deepscape
//
//  The registered view of a surface for its whole life: it holds the surface's live content
//  and, while that content isn't running, a launch card (`LaunchCard`) on top. Subclasses own
//  the content's lifecycle (`TerminalHostView` starts and tears down a Ghostty terminal); this
//  base owns the card and the one rule for where keyboard focus goes inside the surface — the
//  card while it shows, otherwise the content.
//
//  The card is hosted here, in AppKit, rather than drawn by the pane in SwiftUI: its focus
//  then sits inside the surface's own view, where `WindowController` can tell which pane it
//  belongs to (SwiftUI focus lands on the window-wide root hosting view, which names no pane),
//  and Enter is handled by the view that holds that focus.
//

import AppKit
import SwiftUI

class SurfaceHostView: NSView {
    /// The live content, filling this view beneath the card. Set by the subclass.
    private(set) var content: NSView?

    private var card: NSHostingView<AnyView>?
    /// Builds the card for the current theme; `activate` runs the card's action.
    private var makeCard: ((_ theme: ThemeContext, _ activate: @escaping () -> Void) -> AnyView)?
    private var onActivateCard: (() -> Void)?

    /// Where keyboard focus goes while no card shows. Overridden by subclasses whose content
    /// takes focus through a descendant (a page's web view) rather than the content itself.
    var contentFocusTarget: NSView? { content }

    // While the card shows, this view holds keyboard focus for it, so Enter (`keyDown`) runs
    // the card's action.
    override var acceptsFirstResponder: Bool { card != nil }
    override var isFlipped: Bool { true }
    // No intrinsic size and a direct `layout()`, as in `WebViewContainer`, so the content never
    // pushes size changes back up into SwiftUI.
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        for subview in subviews {
            subview.frame = bounds
        }
    }

    /// Install `view` as the live content, beneath the card if one shows. nil removes it.
    /// Content built while the surface is on screen (a page rebuilt by a wake or recycle)
    /// takes on the surface's scheme here, since the next `applyColorScheme` only comes with
    /// the next SwiftUI update.
    func setContent(_ view: NSView?) {
        guard view !== content else { return }
        content?.removeFromSuperview()
        content = view
        guard let view else { return }
        view.frame = bounds
        if let appearance { view.applyColorScheme(appearance.colorScheme) }
        addSubview(view, positioned: .below, relativeTo: card)
    }

    // MARK: Card

    /// Show the card built by `make`, or rebuild it if one already shows (its content or action
    /// changed). `onActivate` runs on a click, a double-click, or Enter.
    func showCard(onActivate: @escaping () -> Void,
                  _ make: @escaping (_ theme: ThemeContext, _ activate: @escaping () -> Void) -> AnyView) {
        makeCard = make
        onActivateCard = onActivate
        if let card {
            card.rootView = renderCard()
            return
        }
        let hadFocus = holdsFocus
        let hosting = NSHostingView(rootView: renderCard())
        hosting.frame = bounds
        addSubview(hosting)
        card = hosting
        if hadFocus { focusContent() }
    }

    /// Remove the card, if one shows.
    func hideCard() {
        guard let card else { return }
        let hadFocus = holdsFocus
        card.removeFromSuperview()
        self.card = nil
        makeCard = nil
        onActivateCard = nil
        if hadFocus { focusContent() }
    }

    private func renderCard() -> AnyView {
        makeCard?(theme, { [weak self] in self?.onActivateCard?() }) ?? AnyView(EmptyView())
    }

    /// The theme this surface renders in, from its appearance — which `TabContentContainerView`
    /// pins to the tab's resolved style.
    private var theme: ThemeContext {
        ThemeContext(scheme: effectiveAppearance.colorScheme)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        card?.rootView = renderCard()
    }

    // MARK: Focus

    /// Give keyboard focus to the surface: the card while it shows, otherwise the content.
    /// The single entry point `TabViewStore.focusView` uses for a hosted surface. A surface
    /// with neither (a fresh browser tab, before its first address) leaves focus where it is —
    /// on its URL bar, which takes focus itself — rather than clearing it.
    func focusContent() {
        guard let target = card != nil ? self : contentFocusTarget else { return }
        window?.makeFirstResponder(target)
    }

    /// Whether the window's keyboard focus is somewhere inside this surface. Focus moves with
    /// the card as it appears or goes only when it was already here, so a background surface
    /// never pulls focus away from the active pane.
    private var holdsFocus: Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }
        return responder.isDescendant(of: self)
    }

    override func keyDown(with event: NSEvent) {
        // Return or keypad Enter activates the card, matching its Enter badge.
        let isEnter = event.keyCode == 36 || event.keyCode == 76
        if card != nil, isEnter, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) {
            onActivateCard?()
            return
        }
        super.keyDown(with: event)
    }
}
