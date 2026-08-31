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
    var action: () -> Void
}

/// A centered message card with an image, a label, an optional selectable detail
/// line, and any number of action buttons laid out in a row.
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
                        Button(button.title, action: button.action)
                            .controlSize(.regular)
                    }
                }
            }
        }
    }
}

#Preview("Error") {
    PlaceholderPanel(bgColor: Color(white: 0.1)) {
        PlaceholderMessage(
            systemImage: "exclamationmark.triangle",
            text: "File not found",
            detail: "/Users/john-doe/Documents/missing-file.md",
            fgColor: .white
        )
    }
    .preferredColorScheme(.dark)
}
