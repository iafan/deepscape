//
//  MessageSheet.swift
//  Deepscape
//
//  A reusable message / confirmation sheet standing in for the app's hand-built NSAlert
//  dialogs: the file-write permission prompt, notification consent, the software-update
//  prompts, and the window.alert / confirm / prompt panels. It covers the shape all of
//  those shared — a title, an optional explanatory line, an optional monospaced detail
//  block, one or two buttons, and an optional text field — so each site no longer
//  reimplements it in AppKit. Pure SwiftUI so it renders in the DeepscapePreview target;
//  the host presents it with SheetPresenter and wires the callbacks.
//

import SwiftUI

struct MessageSheet: View {
    /// The severity of the dialog, which sets its background wash: none for `.normal`, a
    /// caution tint for `.warning`, a red tint for `.error`.
    enum Kind {
        case normal, warning, error

        /// The color washed (subtly) over the whole dialog background.
        var tint: Color? {
            switch self {
            case .normal: nil
            case .warning: .orange
            case .error: .red
            }
        }

        /// The prominent confirm button's fill. Warning uses a darker orange than the wash so
        /// its white label keeps enough contrast (system `.orange` is too light for that).
        var buttonTint: Color? {
            switch self {
            case .normal: nil
            case .warning: Color(red: 0.80, green: 0.42, blue: 0.0)
            case .error: .red
            }
        }
    }

    let title: String
    /// A secondary explanatory line under the title (NSAlert's informativeText). Optional.
    let message: String?
    /// A monospaced, selectable block for machine text — a file path, a build descriptor,
    /// release notes — boxed like ExternalLinkSheet's URL. Optional.
    let detail: String?
    let kind: Kind
    /// When non-nil, shows a single-line text field seeded with this value (window.prompt);
    /// its current contents are passed to `onConfirm`.
    let promptDefault: String?
    let confirmTitle: String
    /// A nil cancel title hides the cancel button, giving a one-button acknowledgement
    /// (window.alert, "up to date", an error notice).
    let cancelTitle: String?
    /// A second choice beside the confirm button. Optional.
    let alternateTitle: String?
    /// Whether Return presses the confirm button. Off for a question that can come up while the
    /// user is typing elsewhere, where a stray Return would answer it.
    let returnConfirms: Bool
    let onConfirm: (String) -> Void
    let onAlternate: () -> Void
    let onCancel: () -> Void

    @State private var fieldText: String
    @FocusState private var fieldFocused: Bool

    init(title: String, message: String? = nil, detail: String? = nil, kind: Kind = .normal,
         promptDefault: String? = nil, confirmTitle: String = "OK", alternateTitle: String? = nil,
         cancelTitle: String? = nil,
         returnConfirms: Bool = true,
         onConfirm: @escaping (String) -> Void = { _ in }, onAlternate: @escaping () -> Void = {},
         onCancel: @escaping () -> Void = {}) {
        self.title = title
        self.message = message
        self.detail = detail
        self.kind = kind
        self.promptDefault = promptDefault
        self.confirmTitle = confirmTitle
        self.alternateTitle = alternateTitle
        self.cancelTitle = cancelTitle
        self.returnConfirms = returnConfirms
        self.onConfirm = onConfirm
        self.onAlternate = onAlternate
        self.onCancel = onCancel
        _fieldText = State(initialValue: promptDefault ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let message {
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let detail {
                Text(detail)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            if promptDefault != nil {
                TextField("", text: $fieldText)
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldFocused)
                    .singleLineInput($fieldText)
                    .onSubmit { onConfirm(fieldText) }
            }

            HStack {
                Spacer()
                if let cancelTitle {
                    DialogButton(title: cancelTitle) { onCancel() }
                }
                if let alternateTitle {
                    DialogButton(title: alternateTitle, respondsToEscape: false) { onAlternate() }
                }
                DialogButton(title: confirmTitle, isDefault: true, respondsToReturn: returnConfirms) {
                    onConfirm(fieldText)
                }
                    // Recolor the prominent confirm button by severity: orange for a warning
                    // (destructive) action, red for an error. Normal keeps the system accent.
                    .tint(kind.buttonTint)
            }
        }
        .padding(20)
        // Hug the content width rather than pinning it: the texts wrap (they use
        // `.fixedSize(horizontal: false, vertical: true)`), so the dialog sizes to its ideal
        // width clamped to this range — narrow for a short line, wider (and wrapping) for a long
        // message — and the hosting window sizes to fit.
        // A sheet opens at the least width, which has to fit the buttons: they don't shrink.
        .frame(minWidth: alternateTitle == nil ? 280 : 400, maxWidth: 520)
        // Fill whatever the hosting window gives, so one that isn't an exact fit has no untinted
        // strips around the content.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A subtle wash over the whole dialog for warning/error kinds; normal leaves the
        // default window background.
        .background(kind.tint?.opacity(0.12).ignoresSafeArea())
        .onAppear { if promptDefault != nil { fieldFocused = true } }
        // A one-button acknowledgement (no cancel) still dismisses on Escape, matching a native
        // single-OK alert. `.onExitCommand` only fires when the SwiftUI view is first responder,
        // which it isn't inside the hosted sheet — so bind Escape via a zero-size button whose
        // keyboard shortcut registers regardless of focus. With a cancel button present, its
        // `.cancelAction` already owns Escape.
        .background {
            if cancelTitle == nil {
                Button("", action: { onConfirm(fieldText) })
                    .keyboardShortcut(.cancelAction)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A dialog's trailing action button, styled to match across all the app's sheets: a capsule
/// at the large control size, with a native-feeling minimum width so short labels ("OK",
/// "Open", "Cancel") don't collapse. The minimum width sits on the label — framing the button
/// itself only pads around the pill — so the pill actually stretches to it.
struct DialogButton: View {
    let title: String
    var isDefault: Bool = false
    /// Whether Return presses a default button (see `MessageSheet.returnConfirms`).
    var respondsToReturn: Bool = true
    /// Whether Escape presses a button that isn't the default: on for the one that cancels.
    var respondsToEscape: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).frame(minWidth: 58)
        }
        .keyboardShortcut(isDefault ? (respondsToReturn ? .defaultAction : nil)
                                    : (respondsToEscape ? .cancelAction : nil))
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .modifier(ProminentIf(isDefault))
        // Keeps its width, so that a narrow dialog can't cut its label off.
        .fixedSize()
    }

    /// `.buttonStyle` can't be applied conditionally inline (the branches are different types),
    /// so gate the prominent style behind a modifier.
    private struct ProminentIf: ViewModifier {
        let on: Bool
        init(_ on: Bool) { self.on = on }
        @ViewBuilder func body(content: Content) -> some View {
            if on { content.buttonStyle(.borderedProminent) } else { content }
        }
    }
}

#Preview("Normal — confirmation") {
    MessageSheet(
        title: "Save changes to “report.txt”?",
        message: "https://example.com is requesting permission to save changes to file:",
        detail: "/Users/jane/Documents/reports/2026/q3/report.txt",
        confirmTitle: "Allow", cancelTitle: "Cancel"
    )
}

#Preview("Normal — acknowledgement") {
    MessageSheet(
        title: "You're using the latest version.",
        detail: "Deepscape 1.0 (build 1234)\ncommit abc1234"
    )
}

#Preview("Normal — prompt") {
    MessageSheet(
        title: "What is your name?",
        promptDefault: "Anonymous", confirmTitle: "OK", cancelTitle: "Cancel"
    )
}

#Preview("Warning") {
    MessageSheet(
        title: "Delete this workspace?",
        message: "This can't be undone.",
        kind: .warning, confirmTitle: "Delete", cancelTitle: "Cancel"
    )
}

#Preview("Error") {
    MessageSheet(
        title: "Couldn't check for updates.",
        message: "The update server could not be reached.",
        kind: .error
    )
}
