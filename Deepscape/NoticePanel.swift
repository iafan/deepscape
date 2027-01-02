//
//  NoticePanel.swift
//  Deepscape
//
//  A dumb, reusable notification strip: a line of text with up to two action buttons
//  and a close (X) affordance, themed by the colors passed in. It renders as a compact
//  horizontal bar meant to sit above content and push it down (e.g. below a browser
//  tab's URL bar). It owns no state and reads no settings — the host supplies the text,
//  the optional button caption/handler, the close handler, and the theme colors — so it
//  can be exercised in isolation (see the DeepscapePreview harness).
//

import SwiftUI

struct NoticePanel: View {
    /// An optional leading SF Symbol shown before the text. When nil, no icon is shown.
    var icon: String?
    /// The message shown on the left. Wraps to at most two lines.
    var text: String
    /// The action button's caption. When nil, no button is shown (X only).
    var buttonTitle: String?
    /// Invoked when the action button is pressed. Ignored when `buttonTitle` is nil.
    var onButton: (() -> Void)?
    /// A second action button, after the first.
    var secondButtonTitle: String?
    var onSecondButton: (() -> Void)?
    /// Invoked when the close (X) button is pressed.
    var onClose: () -> Void

    /// Foreground (text/icon) color for the strip.
    var fg: Color
    /// Font for the message and button caption.
    var font: Font = .system(size: 12)

    var body: some View {
        HStack(spacing: 10) {
            if let icon {
                Image(systemName: icon)
                    .font(font)
                    .foregroundStyle(fg.opacity(0.75))
            }

            Text(text)
                .font(font)
                .foregroundStyle(fg.opacity(0.75))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            if let buttonTitle { button(buttonTitle) { onButton?() } }
            if let secondButtonTitle { button(secondButtonTitle) { onSecondButton?() } }

            CloseButton(color: fg, action: onClose)
                .help("Dismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(font)
                .foregroundStyle(fg.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(fg.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(fg.opacity(0.18), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

#Preview("Notice — button") {
    NoticePanel(
        icon: "exclamationmark.shield",
        text: "Ad-block settings changed. Reload the page for it to take effect.",
        buttonTitle: "Reload",
        onButton: {},
        onClose: {},
        fg: .white
    )
    .frame(width: 520)
    .background(Color(white: 0.12))
    .preferredColorScheme(.dark)
}

#Preview("Notice — no button") {
    NoticePanel(
        text: "This is an informational notice with no action button.",
        buttonTitle: nil,
        onClose: {},
        fg: .black
    )
    .frame(width: 520)
    .background(Color(white: 0.97))
    .preferredColorScheme(.light)
}
