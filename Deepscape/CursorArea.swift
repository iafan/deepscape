//
//  CursorArea.swift
//  Deepscape
//

import SwiftUI

/// A SwiftUI view that registers a cursor rect over its full bounds.
/// Use as an overlay or background to control the cursor in a region.
struct CursorArea: NSViewRepresentable {
    var cursor: NSCursor = .arrow
    var contextMenu: NSMenu? = nil

    func makeNSView(context: Context) -> CursorAreaView {
        let view = CursorAreaView()
        view.cursor = cursor
        view.contextMenu = contextMenu
        return view
    }

    func updateNSView(_ nsView: CursorAreaView, context: Context) {
        nsView.cursor = cursor
        nsView.contextMenu = contextMenu
        nsView.window?.invalidateCursorRects(for: nsView)
    }
}

class CursorAreaView: NSView {
    var cursor: NSCursor = .arrow
    var contextMenu: NSMenu?

    override func rightMouseDown(with event: NSEvent) {
        if let contextMenu {
            NSMenu.popUpContextMenu(contextMenu, with: event, for: self)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: cursor)
    }
}
