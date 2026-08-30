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
