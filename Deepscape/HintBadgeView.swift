//
//  HintBadgeView.swift
//  Deepscape
//
//  One keyboard-hint badge, drawn natively: the label's letters in uppercase on a rounded
//  find-match-colored pill, the typed prefix faded. Mirrors the badge the browser's content
//  script draws (`.ds-hint` in `resources/injected-scripts/hint-navigation/script.js`); both take
//  their look from `HintBadgeTheme`. Laid out by `HintBadgesView`.
//

import SwiftUI

struct HintBadgeStyle {
    var background: Color
    var foreground: Color
    var font: Font
}

struct HintBadgeView: View {
    let label: String
    /// How many leading letters have been typed; they're drawn faded.
    let typedCount: Int
    let style: HintBadgeStyle

    var body: some View {
        let done = String(label.prefix(typedCount)).uppercased()
        let rest = String(label.dropFirst(typedCount)).uppercased()
        (Text(done).foregroundColor(style.foreground.opacity(0.4))
         + Text(rest).foregroundColor(style.foreground))
            .font(style.font)
            .fixedSize()
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            // The shadow lifts the pill off the content beneath; applied to the background
            // alone, so the letters themselves stay crisp, like the page badge's box-shadow.
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .fill(style.background)
                    .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1))
    }
}
