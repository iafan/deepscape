//
//  WindowDragStrip.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

class WindowDragView: NSView {
    var showGrabCursor = false

    override var mouseDownCanMoveWindow: Bool { true }

    override func resetCursorRects() {
        if showGrabCursor {
            addCursorRect(bounds, cursor: .openHand)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if showGrabCursor { NSCursor.closedHand.set() }
        window?.performDrag(with: event)
        if showGrabCursor { resetCursorRects() }
    }
}

struct WindowDragStrip: NSViewRepresentable {
    var showGrabCursor = false

    func makeNSView(context: Context) -> WindowDragView {
        let view = WindowDragView()
        view.showGrabCursor = showGrabCursor
        DispatchQueue.main.async {
            view.window?.isMovableByWindowBackground = true
        }
        return view
    }

    func updateNSView(_ nsView: WindowDragView, context: Context) {
        nsView.showGrabCursor = showGrabCursor
        nsView.window?.invalidateCursorRects(for: nsView)
    }
}
