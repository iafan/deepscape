//
//  WindowDragStrip.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

class WindowDragView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Pass through right-clicks so the tab bar's right-click overlay handles them
        if let event = NSApp.currentEvent, event.type == .rightMouseDown { return nil }
        return super.hitTest(point)
    }
}

struct WindowDragStrip: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragView {
        WindowDragView()
    }

    func updateNSView(_ nsView: WindowDragView, context: Context) {}
}

/// The full-width strip along the window's top edge used to drag the window.
/// Highlights a thin bar along its top edge on hover, matching the split-pane
/// dividers, and exposes the window's context menu on right-click.
struct WindowDragStripBar: View {
    var menu: NSMenu?
    @State private var hovered = false

    var body: some View {
        WindowDragStrip()
            .overlay(CursorArea(contextMenu: menu))
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(
                        hovered
                            ? AppSettings.shared.themeColor("colors.selectionBg")
                            : Color.clear
                    )
                    .frame(height: 4)
                    .allowsHitTesting(false)
            }
            .frame(height: 10)
            .onHover { hovered = $0 }
    }
}
