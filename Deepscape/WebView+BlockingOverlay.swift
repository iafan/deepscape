//
//  WebView+BlockingOverlay.swift
//  Deepscape
//
//  A reusable way to put a modal SwiftUI overlay over a single browser pane while blocking mouse
//  and scroll events from reaching the web view beneath it. Call `PaneBlockingOverlay.present
//  { someCard }` to show an overlay and block the pane, `dismiss()` to remove it, and read
//  `isActive`.
//
//  The crucial constraint: a sibling NSView layered over a WKWebView does NOT stop the web
//  content from receiving mouse events — WebKit picks them up through a path that ignores the
//  overlay's hit testing, so clicks on the "blocked" page still fire. The only reliable fix is a
//  separate window above the pane: events over a child window route to it, so the parent window's
//  web view never receives them, while the overlay's own controls (buttons, text fields) work by
//  normal hit testing inside that window. The page stays visible because the window is
//  transparent and only the overlay's own dimming scrim shades it.
//
//  The overlay draws the scrim itself — shaped to the pane's rect and to the corner radii the
//  host passes in (per-corner, so it matches whatever rounding the surface uses) — and lets the
//  content decide where it sits: `present`'s `layout` closure is handed the overlay (pane) size
//  and the card's own size and returns the card's top-left position within the overlay. The window
//  is sized to fit the card, so on a small pane the card shows in full, overflowing the pane, while
//  the scrim stays within the pane and never bleeds past its rounded corners. The scrim is a plain
//  Shape (no state) framed by AppKit, so a resize just reframes views, preserving the card's
//  SwiftUI state (e.g. a half-typed prompt). Callers can supply an animation to fade or slide the
//  card in on show and out on dismiss — the overlay bakes in none (see `PaneOverlayAnimation`).
//
//  A browser pane's dialogs go through its `PaneDialogs`, which shows them one at a time, but
//  anything that needs a pane-scoped, event-blocking overlay (a permission prompt, an inline
//  confirmation, a plain shield) can reuse the same object.
//

import AppKit
import SwiftUI

/// Decides where a blocking overlay's card is placed. Given the overlay's size (the pane) and the
/// card's own size, returns the card's top-left corner within the overlay — measured from the
/// overlay's top-left, y increasing downward. Centering horizontally is `(overlay.width -
/// card.width) / 2`; a top gap is simply that gap as the `y`.
typealias PaneOverlayLayout = (_ overlaySize: CGSize, _ cardSize: CGSize) -> CGPoint

/// A card centered both ways over the pane — the default when a caller passes no `layout`.
let centeredPaneOverlayLayout: PaneOverlayLayout = { overlay, card in
    CGPoint(x: (overlay.width - card.width) / 2, y: (overlay.height - card.height) / 2)
}

/// The entrance and exit animations for a blocking overlay. Both are handed the card's backing
/// layer and the scrim's (nil when not dimming), both already framed, and add whatever Core
/// Animation they like; the exit must call `completion` when done so the overlay tears its window
/// down. Animating the *layers* — rather than a SwiftUI transform around the content — makes the
/// whole card move as one, including AppKit-drawn control backgrounds (e.g. button pills) that a
/// SwiftUI opacity/offset leaves behind; and because it touches only `opacity` / `transform`, it
/// never disturbs the frames `sync()` manages, and the card can still overflow the pane without
/// being clipped (the overlay's window is sized around it). Callers own the motion; the overlay
/// bakes in none, and shows/hides instantly when none is supplied. `sheetPaneOverlayAnimation`
/// (SheetPaneOverlayAnimation.swift) is a ready-made one.
struct PaneOverlayAnimation {
    typealias Entrance = (_ cardLayer: CALayer, _ scrimLayer: CALayer?) -> Void
    typealias Exit = (_ cardLayer: CALayer, _ scrimLayer: CALayer?,
                      _ completion: @escaping () -> Void) -> Void

    let entrance: Entrance
    let exit: Exit
}

/// Manages a pane-scoped, event-blocking overlay for one browser surface. The surface drives `sync()` from its `layout` / `viewDidMoveToWindow` so the
/// overlay stays glued to the pane as it resizes, moves between windows, and shows/hides with its
/// tab. Frees its window automatically when the surface (and thus this object) is released.
final class PaneBlockingOverlay {
    /// The pane whose web view is being covered. Weak — the surface owns this object.
    private weak var host: NSView?
    /// The borderless child window carrying the overlay, or nil when nothing is showing.
    private var window: NSWindow?
    /// The dimming scrim, clipped to the pane rect; nil when dimming is off.
    private var scrim: NSView?
    /// The hosting view for the caller's card, sized to the card and placed over the pane.
    private var card: NSView?
    /// How the current content wants its card placed within the overlay.
    private var layout: PaneOverlayLayout = centeredPaneOverlayLayout
    /// The entrance/exit animations the caller supplied, if any; nil shows and hides instantly.
    private var animation: PaneOverlayAnimation?
    /// True while an exit animation is playing, so a second dismiss doesn't restart it.
    private var isClosing = false

    /// Room left around the card so its drop shadow isn't clipped when the window hugs the card
    /// (on a pane smaller than the card).
    private let cardMargin: CGFloat = 44

    init(host: NSView) {
        self.host = host
    }

    /// When the overlay last came on screen, which for a background tab's is when the tab is shown;
    /// nil while it isn't.
    private(set) var shownAt: Date?

    /// Whether an overlay is currently up (and thus the pane's events are blocked).
    var isActive: Bool { window != nil }

    /// Show `content` over the host pane, blocking mouse/scroll events from reaching its web view
    /// while it's up. Other panes and tabs stay live. `dim` shades the pane behind the card (pass
    /// `false` for a plain invisible shield). `cornerRadii` is the host pane's own corner rounding
    /// (per-corner) — the dim is shaped to match it so it doesn't bleed past the pane's corners;
    /// pass a zero radii for a square pane. `layout` places the card: it's given the overlay (pane)
    /// size and the card's own size and returns the card's top-left within the overlay (see
    /// `PaneOverlayLayout`); the default centers it. `animation`, if given, animates the card (and
    /// scrim) in on show and out on `dismiss` — see `PaneOverlayAnimation`; nil shows and hides it
    /// instantly. The card keeps its natural size and may exceed a small pane and show in full; the
    /// dim never does. Replaces any overlay already showing.
    func present<Content: View>(dim: Bool = true,
                                cornerRadii: RectangleCornerRadii = RectangleCornerRadii(),
                                layout: @escaping PaneOverlayLayout = centeredPaneOverlayLayout,
                                animation: PaneOverlayAnimation? = nil,
                                @ViewBuilder _ content: () -> Content) {
        tearDown()
        guard let host else { return }
        self.layout = layout
        self.animation = animation
        let panel = PaneModalWindow(contentRect: .zero, styleMask: [.borderless],
                                    backing: .buffered, defer: false)
        panel.isOpaque = false          // let the page show through
        panel.backgroundColor = .clear  // only the scrim shades
        panel.hasShadow = false
        panel.appearance = host.effectiveAppearance   // resolve content against the pane's theme
        panel.contentView = NSView()

        if dim {
            // A plain Shape filling the scrim's frame, shaped to the pane's own corners.
            let scrim = NSHostingView(rootView:
                UnevenRoundedRectangle(cornerRadii: cornerRadii, style: .continuous)
                    .fill(Color.black.opacity(scrimAlpha(for: host)))
            )
            scrim.wantsLayer = true
            panel.contentView?.addSubview(scrim)
            self.scrim = scrim
        }

        let card = NSHostingView(rootView: content())
        card.wantsLayer = true
        panel.contentView?.addSubview(card)
        self.card = card
        self.window = panel

        // Position and, if the pane is currently in a window, attach + show. A background tab's
        // pane has no window yet; `sync()` shows it once the tab is selected.
        sync()

        // Play the caller's entrance once, now that the card and scrim are framed.
        if let animation, let cardLayer = card.layer {
            animation.entrance(cardLayer, scrim?.layer)
        }
    }

    /// Dismiss the current overlay, if any. When an `animation` was supplied to `present` and the
    /// overlay is on screen, its exit plays first and the window is torn down when it finishes;
    /// otherwise the window is removed immediately.
    func dismiss() {
        guard let panel = window else { return }
        if !isClosing, let animation, let cardLayer = card?.layer, panel.isVisible {
            // Keep the window (and thus event blocking) up while the exit plays; a replacing
            // `present` or deinit calls `tearDown()` directly, which force-removes it mid-animation.
            isClosing = true
            animation.exit(cardLayer, scrim?.layer) { [weak self] in
                self?.tearDown()
            }
            return
        }
        tearDown()
    }

    /// Remove the overlay window and drop its views at once, with no exit animation.
    private func tearDown() {
        guard let panel = window else { return }
        window = nil
        shownAt = nil
        scrim = nil
        card = nil
        animation = nil
        isClosing = false
        let parent = panel.parent
        let wasKey = panel.isKeyWindow
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        // Ordering out a key window lets AppKit choose the next key window, and it may pick a
        // *different* Deepscape window rather than this overlay's parent — so a user who switched to
        // this window to answer its dialog would see another window pop forward as it closes. If the
        // overlay held key, hand it back to the parent so the window the user was just in stays key.
        if wasKey { parent?.makeKey() }
    }

    /// Keep the overlay window matched to the host pane's window, size, position, and visibility.
    /// Re-parents it when the pane's shared surface moves to another window, resizes/repositions it
    /// as the pane changes, and hides it while the pane isn't in a window (its tab unselected).
    /// No-op without an overlay. The surface must call this from `layout` and `viewDidMoveToWindow`.
    func sync() {
        guard let panel = window, let card else { return }
        guard let host, let parent = host.window else {
            // Pane not on screen (unselected tab / mid-reparent): detach and hide, keeping the
            // overlay alive to reappear when the tab is shown again.
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            shownAt = nil
            return
        }
        let paneSize = host.bounds.size
        let cardSize = card.fittingSize

        // Ask the content where its card goes (top-left origin, y down), then flip into the pane's
        // own coordinate space (origin at the pane's bottom-left, y up) for AppKit framing.
        let topLeft = layout(paneSize, cardSize)
        let cardRect = CGRect(x: topLeft.x, y: paneSize.height - topLeft.y - cardSize.height,
                              width: cardSize.width, height: cardSize.height)

        // Size the window to the union of the pane rect and the card (grown by a shadow margin), so
        // the dim always covers exactly the pane while the card shows in full even when it overflows
        // a small pane. A contentless shield (zero-size card) needs no shadow room — it's the pane.
        let paneRect = CGRect(origin: .zero, size: paneSize)
        let margin = cardSize == .zero ? 0 : cardMargin
        let contentRect = paneRect.union(cardRect.insetBy(dx: -margin, dy: -margin))

        // Position the window so its embedded pane rect lands exactly over the pane on screen.
        let paneScreen = parent.convertToScreen(host.convert(host.bounds, to: nil))
        let origin = CGPoint(x: paneScreen.minX - (paneRect.minX - contentRect.minX),
                             y: paneScreen.minY - (paneRect.minY - contentRect.minY))
        panel.setFrame(CGRect(origin: origin, size: contentRect.size), display: true)

        // Frame the scrim and card within the window, offset so the pane rect maps to the pane.
        scrim?.frame = paneRect.offsetBy(dx: -contentRect.minX, dy: -contentRect.minY)
        card.frame = cardRect.offsetBy(dx: -contentRect.minX, dy: -contentRect.minY)

        // Only (re)attach — and take key/focus — when the parent actually changed. Doing it on
        // every call would fire on each layout pass during a live resize, yanking focus back from
        // a text field mid-type. The reposition above is all a resize needs.
        guard panel.parent !== parent else { return }
        panel.parent?.removeChildWindow(panel)
        parent.addChildWindow(panel, ordered: .above)
        shownAt = Date()

        // Take keyboard focus into the card — but only when this pane's own surface currently holds
        // it in the frontmost window. `addChildWindow` above already shows the overlay above its
        // pane; if we're not the focused surface we stop here, so the dialog appears without
        // stealing focus from another pane in this window, another window, or another app (a page
        // that alerts from a background tab or a backgrounded window shouldn't yank focus). We
        // `makeKey` rather than `makeKeyAndOrderFront` so even when we do take focus we don't reorder
        // the window stack and pull the whole window forward. When focused, key status lets the
        // card's buttons' Return / Escape equivalents fire and its text field type; first responder
        // on the card starts typing immediately.
        guard parent.isKeyWindow, hostHoldsKeyboardFocus else { return }
        panel.makeKey()
        panel.makeFirstResponder(card)
    }

    /// Whether the host pane's own view tree currently holds its window's keyboard focus — the first
    /// responder is the host or a descendant of it (a focused WKWebView's content view is nested
    /// inside the pane). Used to decide whether a freshly attached overlay may take focus: it should
    /// only do so when the surface that raised it was the one that had focus.
    private var hostHoldsKeyboardFocus: Bool {
        guard let host, let responder = host.window?.firstResponder as? NSView else { return false }
        return responder === host || responder.isDescendant(of: host)
    }

    /// The dim's opacity for the pane's theme — heavier in dark, lighter in light.
    private func scrimAlpha(for view: NSView) -> CGFloat {
        view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.45 : 0.22
    }

    deinit {
        tearDown()
    }
}

/// A borderless window that can still become key, so a hosted overlay's text field accepts typing
/// and its buttons' Return / Escape shortcuts fire. It never becomes the main window, so the
/// pane's real window keeps its main-window status behind the modal.
final class PaneModalWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
