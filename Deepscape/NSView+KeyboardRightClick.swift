//
//  NSView+KeyboardRightClick.swift
//  Deepscape
//
//  A synthetic right-mouse-down for opening a view's context menu from the keyboard (leader `/`,
//  `SurfaceRegistry.showContextMenu`), placed where a real right-click would most likely be.
//

import AppKit

extension NSView {
    /// A right-mouse-down at the pointer when it's over the view's visible area, otherwise at
    /// that area's center — with the keyboard, the pointer is often over another pane or display.
    /// Addressed to the view's window; nil while the view is off-window or entirely clipped.
    func keyboardRightClick() -> NSEvent? {
        guard let window else { return nil }
        let visible = visibleRect
        guard !visible.isEmpty else { return nil }
        let pointer = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        let point = visible.contains(pointer) ? pointer : NSPoint(x: visible.midX, y: visible.midY)
        return NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: convert(point, to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )
    }
}
