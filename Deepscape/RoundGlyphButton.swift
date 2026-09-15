//
//  RoundGlyphButton.swift
//  Deepscape
//
//  A round icon button: an SF Symbol centered in a circle that is clear at rest, washes to a
//  low-opacity `color` fill on hover, and darkens further while pressed. The shared base for
//  the tab strip's close (X) and status (mic/camera/audio) affordances and `NoticePanel`'s
//  dismiss control, so they all read identically. Dumb and self-contained — it owns only its
//  hover state and reads no settings; the host supplies the symbol, diameter, color, and action.
//

import SwiftUI

struct RoundGlyphButton: View {
    /// The SF Symbol drawn in the circle.
    var symbol: String
    /// The circle's diameter; the glyph is scaled to `glyphScale` of it.
    var diameter: CGFloat = 18
    /// The glyph's foreground color and the color of its hover/press wash.
    var color: Color
    /// Glyph size as a fraction of the diameter (default half, matching the close X).
    var glyphScale: CGFloat = 0.5
    /// Weight of the glyph.
    var glyphWeight: Font.Weight = .semibold
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: diameter * glyphScale, weight: glyphWeight))
                .foregroundStyle(color.opacity(0.85))
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
        }
        .buttonStyle(RoundGlyphButtonStyle(color: color, hovering: hovering))
        .onHover { hovering = $0 }
    }
}

/// Draws the round button's background: clear at rest, `color` at low opacity on hover, and at
/// higher opacity while pressed — so the button darkens/lightens against its host.
private struct RoundGlyphButtonStyle: ButtonStyle {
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
        RoundGlyphButton(symbol: "xmark", diameter: 18, color: .white, action: {})
        RoundGlyphButton(symbol: "mic.fill", diameter: 18, color: .white, action: {})
        RoundGlyphButton(symbol: "speaker.wave.2.fill", diameter: 24, color: .white, action: {})
    }
    .padding(30)
    .background(Color(white: 0.12))
    .preferredColorScheme(.dark)
}
