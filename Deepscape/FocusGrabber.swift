import SwiftUI

/// Invisible NSViewRepresentable that reliably drives SwiftUI focus via AppKit.
/// Sets @FocusState when the view is added to a window while enabled, and again each time it
/// becomes enabled — more reliable than onAppear in mixed SwiftUI/AppKit environments.
struct FocusGrabber: NSViewRepresentable {
    @FocusState.Binding var isFocused: Bool
    /// Whether to claim focus. Non-active panes (e.g. the other quadrants of a freshly loaded
    /// split) must not steal keyboard focus, or the tab highlight and the real first responder
    /// end up on different panes. Turning it on claims focus too, so a view that already
    /// exists takes focus when its pane is activated or its window becomes key.
    var isEnabled: Bool = true

    func makeNSView(context: Context) -> FocusGrabberView {
        let view = FocusGrabberView()
        view.onGrab = { [self] in isFocused = true }
        view.isEnabled = isEnabled
        return view
    }

    func updateNSView(_ nsView: FocusGrabberView, context: Context) {
        nsView.onGrab = { [self] in isFocused = true }
        nsView.isEnabled = isEnabled
    }
}

class FocusGrabberView: NSView {
    var onGrab: (() -> Void)?
    /// Acted on only at the rising edge, so re-renders while enabled don't pull focus back
    /// from somewhere the user moved it.
    var isEnabled = false {
        didSet { if isEnabled, !oldValue { grab() } }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if isEnabled { grab() }
    }

    /// Deferred past the current SwiftUI update / AppKit attach, and dropped if the view was
    /// disabled or left its window meanwhile.
    private func grab() {
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isEnabled, self.window != nil else { return }
            self.onGrab?()
        }
    }
}

/// Invisible NSViewRepresentable that selects all text in the focused field whenever
/// `isFocused` transitions to true. SwiftUI's `TextField` places the caret at the click
/// point (or end) on focus; this reaches the window's field editor once focus has settled
/// and selects its whole contents, so focusing the URL bar highlights the address ready to
/// be overtyped (matching a browser's address bar). A focusing click that drags out a
/// selection, or a double-click that selects a word, keeps that selection.
struct SelectAllOnFocus: NSViewRepresentable {
    var isFocused: Bool
    /// Bumping this re-selects the whole contents while the field stays focused (e.g. the
    /// URL bar's Esc, which reverts the text and highlights it). Only changes are acted on.
    var selectAllRequest: Int = 0

    func makeNSView(context: Context) -> NSView {
        context.coordinator.wasFocused = isFocused
        context.coordinator.lastRequest = selectAllRequest
        return NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let coordinator = context.coordinator
        if selectAllRequest != coordinator.lastRequest {
            coordinator.lastRequest = selectAllRequest
            if isFocused { coordinator.selectAllWhenSettled(anchor: nsView, keepingUserSelection: false) }
        }
        // Only act on the rising edge (unfocused → focused), not on every re-render while
        // the field stays focused, so we don't clobber a selection the user is adjusting.
        guard isFocused, !coordinator.wasFocused else {
            coordinator.wasFocused = isFocused
            return
        }
        coordinator.wasFocused = isFocused
        coordinator.selectAllWhenSettled(anchor: nsView, keepingUserSelection: true)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var wasFocused = false
        var lastRequest = 0

        /// Select the field editor's whole contents, ordered *after* the click that focused
        /// the field has fully landed. A mouse-down on the field runs the field editor's own
        /// nested event-tracking loop (in `.eventTracking` mode) which, on mouse-up, sets the
        /// caret at the click point — clobbering any selection we make before it. A plain
        /// `DispatchQueue.main.async` is drained *inside* that tracking loop, so it fires too
        /// early. Scheduling in `.default` mode instead does not run until the tracking loop
        /// exits, so our selection is applied last and sticks. For keyboard/programmatic focus
        /// there's no tracking loop and it simply runs on the next default-mode pass.
        ///
        /// `keepingUserSelection` leaves a non-empty selection alone: once the tracking loop
        /// exits, a plain click has left only a caret, while a drag or a double-click has left
        /// the range the user chose, which select-all would otherwise replace on mouse-up.
        func selectAllWhenSettled(anchor: NSView?, keepingUserSelection: Bool) {
            RunLoop.main.perform(inModes: [.default]) {
                Coordinator.selectAll(in: anchor, keepingUserSelection: keepingUserSelection)
            }
        }

        private static func selectAll(in anchor: NSView?, keepingUserSelection: Bool) {
            guard let editor = anchor?.window?.firstResponder as? NSText else { return }
            if keepingUserSelection, editor.selectedRange.length > 0 { return }
            editor.selectAll(nil)
        }
    }
}
