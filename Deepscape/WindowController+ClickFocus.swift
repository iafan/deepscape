import AppKit

/// Focus-follows-click and focus on becoming key: which pane a click activates, and when
/// keyboard focus moves into the active pane's surface. Driven by `DeepscapeWindow.sendEvent`
/// and the window's didBecomeKey observer.
extension WindowController {
    /// Make the pane under a mouse-down active before the event is dispatched, so the view it
    /// lands on (`clickedView`) passes `admitsFirstResponder` when it takes focus. Returns
    /// whether the click switched panes.
    ///
    /// Unless the click lands on a text field, focus moves into the newly active pane right
    /// away rather than in `paneClickDidDispatch`: the clicked view may track the mouse until
    /// it's released (the tab bar tells a click from a drag that way), and focus would wait
    /// for the release. A text field takes focus itself, and a surface taking it while the
    /// field tracks the click would tear its editor down (see
    /// `DeepscapeWindow.admitsFocusChangeDuringClick`).
    func paneClickWillDispatch(_ event: NSEvent, onto clickedView: NSView?) -> Bool {
        guard let target = pane(at: event.locationInWindow), target.id != activeGroupID else {
            return false
        }
        activeGroupID = target.id
        if !Self.isTextInput(clickedView) { focusActivePaneSurface() }
        return true
    }

    /// Whether `view` is, or sits inside, an AppKit text field or text view.
    private static func isTextInput(_ view: NSView?) -> Bool {
        var view = view
        while let current = view {
            if current is NSTextField || current is NSTextView { return true }
            view = current.superview
        }
        return false
    }

    /// Settle focus once a mouse-down has been fully handled — for a text field, past the
    /// field editor's tracking loop. Focus the click placed itself stands (a click into the
    /// URL bar keeps its field focused). Otherwise focus moves into the active pane's surface
    /// when the click switched panes, so a click on a pane's tab bar still takes focus off the
    /// previous pane, or when focus sits outside the active pane.
    func paneClickDidDispatch(switchedPane: Bool, clickMovedFocus: Bool) {
        guard !clickMovedFocus, switchedPane || !focusIsInActivePane else { return }
        focusActivePaneSurface()
    }

    /// The window became key: move focus into the active pane's surface if it isn't there
    /// already. On session restore the pane tree is built before the window is key, so focus
    /// may sit nowhere, or wherever AppKit's key-view loop put it. Focus already in the active
    /// pane is left alone — a URL bar the user was typing in stays focused across an app
    /// switch.
    func windowDidBecomeKeyFocusActivePane() {
        // A click that made the window key is settled by `paneClickDidDispatch` once it's
        // handled; focusing here would land inside the click and override it.
        if NSApp.currentEvent?.type == .leftMouseDown { return }
        if !focusIsInActivePane { focusActivePaneSurface() }
    }

    /// Whether keyboard focus is in the active pane: inside its surface, or in a text field
    /// (the URL bar) drawn within its frame — chrome sits outside every surface, so only
    /// its position ties it to a pane.
    private var focusIsInActivePane: Bool {
        guard let window, let responder = window.firstResponder as? NSView else { return false }
        if let editor = responder as? NSTextView, editor.isFieldEditor {
            let frame = editor.convert(editor.bounds, to: nil)
            return activeGroup.frameInWindow.contains(NSPoint(x: frame.midX, y: frame.midY))
        }
        guard let surfaceID = SurfaceRegistry.shared.surfaceID(containing: responder) else { return false }
        return tabLocation(forSurface: surfaceID)?.group.id == activeGroupID
    }
}
