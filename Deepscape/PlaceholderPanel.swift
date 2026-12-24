//
//  PlaceholderPanel.swift
//  Deepscape
//

import SwiftUI

struct PlaceholderPanel<Content: View>: View {
    var bgColor: Color
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            bgColor
            content
        }
        .ignoresSafeArea()
    }
}

/// A labeled action shown as a button in a `PlaceholderMessage`.
struct PlaceholderButton: Identifiable {
    let id = UUID()
    var title: String
    /// The message's main action: drawn bold, and run by double-clicking anywhere on the pane.
    /// Left off where a double-click must not decide for the user (trusting a rejected
    /// certificate, widening a page's file access).
    var isDefault = false
    var action: () -> Void
}

extension View {
    /// Runs `action` on a double-click anywhere in the space this view is offered, empty
    /// area included — a pane's whole surface becomes the target, not just its centered
    /// content. Shared by `LaunchCard` and `PlaceholderMessage`.
    func activatesOnDoubleClick(_ action: (() -> Void)?) -> some View {
        Group {
            if let action {
                frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2, perform: action)
            } else {
                self
            }
        }
    }
}

/// A centered message card with an image, a label, an optional selectable detail
/// line, and any number of action buttons laid out in a row. Double-clicking anywhere
/// on the pane runs the default button (`PlaceholderButton.isDefault`), if any.
struct PlaceholderMessage: View {
    var systemImage: String
    var text: String
    var detail: String?
    var buttons: [PlaceholderButton] = []
    var fgColor: Color

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(fgColor.opacity(0.2))
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(fgColor.opacity(0.5))
            if let detail {
                Text(detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(fgColor.opacity(0.4))
                    .textSelection(.enabled)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, 40)
            }
            if !buttons.isEmpty {
                HStack(spacing: 8) {
                    ForEach(buttons) { button in
                        // Plain, theme-driven styling so the label follows `fgColor` in both
                        // light and dark, matching the app's other placeholder chrome rather
                        // than the system accent (which rendered white text).
                        Button(action: button.action) {
                            Text(button.title)
                                .font(.system(size: 12, weight: button.isDefault ? .semibold : .regular))
                                .foregroundStyle(fgColor.opacity(0.75))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(fgColor.opacity(0.08))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(fgColor.opacity(0.15), lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 4)
            }
        }
        .activatesOnDoubleClick(buttons.first(where: \.isDefault)?.action)
    }
}

#Preview("Error") {
    PlaceholderPanel(bgColor: Color(white: 0.1)) {
        PlaceholderMessage(
            systemImage: "exclamationmark.triangle",
            text: "File not found",
            detail: "/Users/john-doe/Documents/missing-file.md",
            buttons: [
                PlaceholderButton(title: "Reload", isDefault: true) {},
                PlaceholderButton(title: "Go Back") {},
            ],
            fgColor: .white
        )
    }
    .preferredColorScheme(.dark)
}
