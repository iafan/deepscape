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
                .overlay(CursorArea())
            content
        }
        .ignoresSafeArea()
    }
}

/// A centered message card with an image, a label, and an optional selectable detail line.
struct PlaceholderMessage: View {
    var systemImage: String
    var text: String
    var detail: String?
    var buttonTitle: String?
    var onButtonTap: (() -> Void)?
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
            if let buttonTitle, let onButtonTap {
                Button(buttonTitle, action: onButtonTap)
                    .controlSize(.regular)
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
