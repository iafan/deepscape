//
//  CloseButton.swift
//  Deepscape
//
//  A round close (X) button: an `xmark` glyph in a circle that is clear at rest, washes to
//  a low-opacity `color` fill on hover, and darkens further while pressed. Reused by the tab
//  strip's per-tab close affordance and by `NoticePanel`'s dismiss control, so the two read
//  identically. Dumb and self-contained — it owns only its hover state and reads no settings;
//  the host supplies the diameter, the color, and the action.
//

import SwiftUI

struct CloseButton: View {
    /// The circle's diameter; the X glyph is scaled to half of it.
    var diameter: CGFloat = 18
    /// The foreground color of the X and its hover/press wash.
    var color: Color
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: diameter * 0.5, weight: .semibold))
                .foregroundStyle(color.opacity(0.85))
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
        }
        .buttonStyle(CloseButtonStyle(color: color, hovering: hovering))
        .onHover { hovering = $0 }
    }
}

/// Draws the close circle's background: clear at rest, `color` at low opacity on hover, and
/// at higher opacity while pressed — so the round button darkens/lightens against its host.
private struct CloseButtonStyle: ButtonStyle {
    let color: Color
    let hovering: Bool

    func makeBody(configuration: Configuration) -> some View {
        let fill = configuration.isPressed ? color.opacity(0.28)
            : hovering ? color.opacity(0.14) : Color.clear
        return configuration.label
            .background(Circle().fill(fill))
    }
}

#Preview {
    HStack(spacing: 24) {
        CloseButton(diameter: 18, color: .white, action: {})
        CloseButton(diameter: 24, color: .white, action: {})
    }
    .padding(30)
    .background(Color(white: 0.12))
    .preferredColorScheme(.dark)
}
