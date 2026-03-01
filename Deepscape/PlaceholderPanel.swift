//
//  PlaceholderPanel.swift
//  Deepscape
//

import SwiftUI

struct PlaceholderPanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .overlay(CursorArea())
            content
            VStack {
                EllipticalGradient(
                    colors: [.black.opacity(0.4), .clear],
                    center: .init(x: 0.5, y: -0.5),
                    startRadiusFraction: 0,
                    endRadiusFraction: 1
                )
                .frame(height: 60)
                Spacer()
            }
            .allowsHitTesting(false)
        }
    }
}

/// A centered message card with an image, a label, and an optional selectable detail line.
struct PlaceholderMessage: View {
    var systemImage: String
    var text: String
    var detail: String?
    var buttonTitle: String?
    var onButtonTap: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.white.opacity(0.2))
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Color(white: 136.0 / 255))
            if let detail {
                Text(detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color(white: 100.0 / 255))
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

/// The Deepscape "D" logo, matching the original SVG from a 17×17 viewBox.
struct DeepscapeLogo: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 17
        let sy = rect.height / 17
        var p = Path()

        // Outer rounded-D shape
        p.move(to: CGPoint(x: 9 * sx, y: 0))
        p.addCurve(to: CGPoint(x: 17 * sx, y: 8 * sy),
                   control1: CGPoint(x: 13.4183 * sx, y: 0),
                   control2: CGPoint(x: 17 * sx, y: 3.58172 * sy))
        p.addLine(to: CGPoint(x: 17 * sx, y: 17 * sy))
        p.addLine(to: CGPoint(x: 8 * sx, y: 17 * sy))
        p.addCurve(to: CGPoint(x: 0, y: 9 * sy),
                   control1: CGPoint(x: 3.58172 * sx, y: 17 * sy),
                   control2: CGPoint(x: 0, y: 13.4183 * sy))
        p.addLine(to: CGPoint(x: 0, y: 0))
        p.closeSubpath()

        // Inner circle (hole)
        p.move(to: CGPoint(x: 8.5 * sx, y: 2 * sy))
        p.addCurve(to: CGPoint(x: 2 * sx, y: 8.5 * sy),
                   control1: CGPoint(x: 4.91015 * sx, y: 2 * sy),
                   control2: CGPoint(x: 2 * sx, y: 4.91015 * sy))
        p.addCurve(to: CGPoint(x: 8.5 * sx, y: 15 * sy),
                   control1: CGPoint(x: 2 * sx, y: 12.0899 * sy),
                   control2: CGPoint(x: 4.91015 * sx, y: 15 * sy))
        p.addCurve(to: CGPoint(x: 15 * sx, y: 8.5 * sy),
                   control1: CGPoint(x: 12.0899 * sx, y: 15 * sy),
                   control2: CGPoint(x: 15 * sx, y: 12.0899 * sy))
        p.addCurve(to: CGPoint(x: 8.5 * sx, y: 2 * sy),
                   control1: CGPoint(x: 15 * sx, y: 4.91015 * sy),
                   control2: CGPoint(x: 12.0899 * sx, y: 2 * sy))
        p.closeSubpath()

        return p
    }
}

#Preview("Default") {
    PlaceholderPanel {
        DeepscapeLogo()
            .fill(.white.opacity(0.2), style: FillStyle(eoFill: true))
            .frame(width: 40, height: 40)
    }
    .preferredColorScheme(.dark)
}

#Preview("Error") {
    PlaceholderPanel {
        PlaceholderMessage(
            systemImage: "exclamationmark.triangle",
            text: "File not found",
            detail: "/Users/john-doe/Documents/missing-file.md"
        )
    }
    .preferredColorScheme(.dark)
}
