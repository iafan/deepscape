//
//  CloseButton.swift
//  Deepscape
//
//  The round close (X) affordance: an `xmark` in a circle that washes on hover/press. A thin
//  wrapper over `RoundGlyphButton` (the shared round-icon base), pinned to the `xmark` symbol,
//  so the tab strip's per-tab close and `NoticePanel`'s dismiss read identically. The host
//  supplies the diameter, the color, and the action.
//

import SwiftUI

struct CloseButton: View {
    /// The circle's diameter; the X glyph is scaled to half of it.
    var diameter: CGFloat = 18
    /// The foreground color of the X and its hover/press wash.
    var color: Color
    var action: () -> Void

    var body: some View {
        RoundGlyphButton(glyph: .symbol("xmark"), diameter: diameter, color: color, action: action)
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
