//
//  OwnedPaneParking.swift
//  Deepscape
//
//  Where an owned pane's view waits while no tab shows it (see `OwnedPane`): in its owner's
//  window, inside a zero-size, clipping lot at the back of the window's content, so none of it
//  reaches the screen or takes a click; nor does it take keyboard focus, which the window
//  refuses to any surface without a tab there (`WindowController.admitsFirstResponder`).
//  WebKit treats a page as visible when its view is in a window that is on screen and not
//  covered, whatever the view's frame or clipping, so a parked page gets a shown tab's
//  treatment. Hidden any other way it would stall: in no window, WebKit loads no media for it
//  ("not allowed to load in background"); in a window off screen, WebKit prepares its process
//  for suspension once its load ends, which stops media buffering, so a stream that hadn't
//  started yet never does. A tab showing the pane takes its view out of the lot by adding it to
//  its own hierarchy (`TabContentContainer.host`).
//

import AppKit

enum OwnedPaneParking {
    /// The size a parked page lays out at: a page sized to nothing can lay out its player
    /// controls wrong, and an app's script may drive them.
    private static let size = NSSize(width: 1280, height: 800)

    /// Moves `view` into `window`'s lot, unless it's there already; true when it moved.
    @discardableResult
    static func park(_ view: NSView, in window: NSWindow) -> Bool {
        guard let lot = lot(in: window), view.superview !== lot else { return false }
        view.removeFromSuperview()
        view.frame = NSRect(origin: .zero, size: size)
        lot.addSubview(view)
        return true
    }

    /// Takes `view` out of the lot holding it, if any.
    static func unpark(_ view: NSView) {
        if view.superview is ParkingLot { view.removeFromSuperview() }
    }

    /// `window`'s lot, added behind its content on first use.
    private static func lot(in window: NSWindow) -> ParkingLot? {
        guard let content = window.contentView else { return nil }
        if let lot = content.subviews.lazy.compactMap({ $0 as? ParkingLot }).first { return lot }
        let lot = ParkingLot(frame: .zero)
        content.addSubview(lot, positioned: .below, relativeTo: nil)
        return lot
    }
}

/// Holds parked panes out of sight: sized to nothing and clipping, it draws none of them, and
/// it passes over clicks and keeps them out of the accessibility tree.
private final class ParkingLot: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
}
