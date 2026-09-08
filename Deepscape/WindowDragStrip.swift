//
//  WindowDragStrip.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

class WindowDragView: NSView {
    var contextMenu: NSMenu?

    /// The window frame captured the moment we expanded to full screen, so a
    /// second double-click can restore it. We track this ourselves rather than
    /// using NSWindow.zoom(_:) because AppKit's zoom bookkeeping is corrupted by
    /// macOS's own edge/toolbar double-click resizing — it can silently record a
    /// full-screen frame as the "restore" frame, leaving nothing to collapse to.
    private var preExpandFrame: NSRect?

    // Return false so AppKit does not auto-move the window on mouse-down and
    // instead delivers mouseDown to us — otherwise we could never detect the
    // double-click. We perform the drag manually via performDrag(with:).
    override var mouseDownCanMoveWindow: Bool { false }

    // The strip is overlaid on top of the pane content, so it covers the tab bar that sits
    // in the window's top edge. Without this, a click on a tab button would be swallowed by
    // the strip. On a left- or right-mouse-down, if a tab button sits beneath us at this
    // point, yield the event by returning nil so the tab handles it (selection on left, its
    // context menu on right) instead of the strip (drag on left, window menu on right). Empty
    // parts of the strip still return self, so dragging and the window menu keep working.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let normal = super.hitTest(point)
        guard normal === self, let type = NSApp.currentEvent?.type,
              type == .leftMouseDown || type == .rightMouseDown else { return normal }
        guard let contentView = window?.contentView,
              let windowPoint = superview?.convert(point, to: nil) else { return normal }
        return Self.tabView(in: contentView, atWindowPoint: windowPoint) != nil ? nil : normal
    }

    /// The first tab-strip view (in `view`'s subtree) that has a tab button under
    /// `windowPoint`, or nil if none — used to decide whether to yield a click to a tab.
    private static func tabView(in view: NSView, atWindowPoint windowPoint: NSPoint) -> NSView? {
        if let strip = view as? TabDragAreaView, strip.containsTab(atWindowPoint: windowPoint) {
            return strip
        }
        for sub in view.subviews {
            if let found = tabView(in: sub, atWindowPoint: windowPoint) { return found }
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        // Double-click expands the window to fill the screen and collapses it
        // back to the remembered frame, matching macOS title-bar behavior.
        if event.clickCount == 2 {
            toggleExpansion()
            return
        }
        // The window is kept non-movable so a tab press can't drag it (see
        // WindowManager.createWindow). This strip *is* the sanctioned move handle, so
        // re-enable movement just for the duration of this drag. `performDrag` runs a
        // nested loop until mouse-up, so restoring afterward is safe.
        let wasMovable = window?.isMovable ?? true
        window?.isMovable = true
        window?.performDrag(with: event)
        window?.isMovable = wasMovable
    }

    private func toggleExpansion() {
        guard let window else { return }
        if let saved = preExpandFrame {
            // Collapse back to the frame captured before we expanded.
            preExpandFrame = nil
            window.setFrame(saved, display: true, animate: true)
        } else {
            // Save the current frame explicitly, then expand. Capturing it only
            // here (not on arbitrary geometry changes) keeps the restore target
            // correct even if the window was resized between clicks.
            let target = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
            preExpandFrame = window.frame
            window.setFrame(target, display: true, animate: true)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let contextMenu {
            NSMenu.popUpContextMenu(contextMenu, with: event, for: self)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
}

struct WindowDragStrip: NSViewRepresentable {
    var menu: NSMenu?

    func makeNSView(context: Context) -> WindowDragView {
        let view = WindowDragView()
        view.contextMenu = menu
        return view
    }

    func updateNSView(_ nsView: WindowDragView, context: Context) {
        nsView.contextMenu = menu
    }
}

/// The full-width strip along the window's top edge used to drag the window.
/// Highlights a thin bar along its top edge on hover, matching the split-pane
/// dividers, and exposes the window's context menu on right-click.
struct WindowDragStripBar: View {
    var menu: NSMenu?
    @State private var hovered = false

    var body: some View {
        WindowDragStrip(menu: menu)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(
                        hovered
                            ? AppSettings.shared.globalTheme.color("colors.selectionBg")
                            : Color.clear
                    )
                    .frame(height: 4)
                    .allowsHitTesting(false)
            }
            .frame(height: 20)
            .onHover { hovered = $0 }
    }
}
