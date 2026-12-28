//
//  RightClickCatcher.swift
//  Deepscape
//
//  Gives a SwiftUI view an AppKit context menu, built when it opens. Used by the rows of the
//  Layout Tree window and by the dividers between split panes.
//

import AppKit
import SwiftUI

/// Transparent overlay that shows `menu` on right/control-click and lets every other
/// event (left-click, hover, scroll) fall through to the SwiftUI content beneath.
struct RightClickCatcher: NSViewRepresentable {
    let menu: () -> NSMenu?

    func makeNSView(context: Context) -> NSView { CatcherView(menu: menu) }
    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? CatcherView)?.menuProvider = menu
    }

    private final class CatcherView: NSView {
        var menuProvider: () -> NSMenu?
        init(menu: @escaping () -> NSMenu?) {
            self.menuProvider = menu
            super.init(frame: .zero)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        // Only claim right-clicks and control-clicks; return nil for everything else so
        // the underlying button/hover keeps working.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            switch event.type {
            case .rightMouseDown, .rightMouseUp:
                return super.hitTest(point)
            case .leftMouseDown, .leftMouseUp:
                return event.modifierFlags.contains(.control) ? super.hitTest(point) : nil
            default:
                return nil
            }
        }

        override func menu(for event: NSEvent) -> NSMenu? { menuProvider() }
    }
}
