import SwiftUI

/// Invisible NSViewRepresentable that reliably drives SwiftUI focus via AppKit.
/// Sets @FocusState when the view is added to a window, which is more
/// reliable than onAppear in mixed SwiftUI/AppKit environments.
struct FocusGrabber: NSViewRepresentable {
    @FocusState.Binding var isFocused: Bool

    func makeNSView(context: Context) -> FocusGrabberView {
        let view = FocusGrabberView()
        view.onAttach = { [self] in isFocused = true }
        return view
    }

    func updateNSView(_ nsView: FocusGrabberView, context: Context) {
        nsView.onAttach = { [self] in isFocused = true }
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
