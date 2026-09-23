import SwiftUI

/// Invisible NSViewRepresentable that reliably drives SwiftUI focus via AppKit.
/// Sets @FocusState when the view is added to a window, which is more
/// reliable than onAppear in mixed SwiftUI/AppKit environments.
struct FocusGrabber: NSViewRepresentable {
    @FocusState.Binding var isFocused: Bool
    /// Whether to actually claim focus on attach. Non-active panes (e.g. the other
    /// quadrants of a freshly loaded split) must not steal keyboard focus, or the tab
    /// highlight and the real first responder end up on different panes.
    var isEnabled: Bool = true

    func makeNSView(context: Context) -> FocusGrabberView {
        let view = FocusGrabberView()
        view.onAttach = { [self] in if isEnabled { isFocused = true } }
        return view
    }

    func updateNSView(_ nsView: FocusGrabberView, context: Context) {
        nsView.onAttach = { [self] in if isEnabled { isFocused = true } }
    }
}

class FocusGrabberView: NSView {
    var onAttach: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onAttach?()
        }
    }
}

/// Invisible NSViewRepresentable that selects all text in the focused field whenever
/// `isFocused` transitions to true. SwiftUI's `TextField` places the caret at the click
/// point (or end) on focus; this reaches the window's field editor once focus has settled
/// and selects its whole contents, so focusing the URL bar highlights the address ready to
/// be overtyped (matching a browser's address bar).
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
            if isFocused { coordinator.selectAllWhenSettled(anchor: nsView) }
        }
        // Only act on the rising edge (unfocused → focused), not on every re-render while
        // the field stays focused, so we don't clobber a selection the user is adjusting.
        guard isFocused, !coordinator.wasFocused else {
            coordinator.wasFocused = isFocused
            return
        }
        coordinator.wasFocused = isFocused
        coordinator.selectAllWhenSettled(anchor: nsView)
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
        func selectAllWhenSettled(anchor: NSView?) {
            RunLoop.main.perform(inModes: [.default]) {
                Coordinator.selectAll(in: anchor)
            }
        }

        private static func selectAll(in anchor: NSView?) {
            guard let editor = anchor?.window?.firstResponder as? NSText else { return }
            editor.selectAll(nil)
        }
    }
}
