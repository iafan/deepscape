//
//  HintBadgesView.swift
//  Deepscape
//
//  The letter badges of keyboard hint navigation, drawn natively over a surface that can't
//  host an injected overlay (a terminal; `TerminalHintController`). Mirrors the badges the
//  browser's content script draws (`resources/injected-scripts/hint-navigation/script.js`):
//  find-match colors, bold uppercase letters, the typed prefix faded, and badges that no
//  longer match the typed letters hidden.
//

import SwiftUI

struct HintBadge: Identifiable {
    let id: Int
    let label: String
    /// The top-left of the badge's target, in the overlay's (flipped) coordinates.
    let anchor: CGPoint
}

struct HintBadgeStyle {
    var background: Color
    var foreground: Color
    var font: Font
}

struct HintBadgesView: View {
    let badges: [HintBadge]
    /// The letters typed so far; only badges whose label starts with them show.
    let typed: String
    let style: HintBadgeStyle

    /// Points a badge sits up-left of its target's corner, and the least it keeps from the
    /// overlay's top/left edge — mirrors `HINT_NUDGE` / `HINT_INSET` in the browser's script.
    private static let nudge: CGFloat = 3
    private static let inset: CGFloat = 1

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(badges.filter { $0.label.hasPrefix(typed) }) { badge in
                label(badge.label)
                    .offset(x: max(Self.inset, badge.anchor.x - Self.nudge),
                            y: max(Self.inset, badge.anchor.y - Self.nudge))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func label(_ label: String) -> some View {
        let done = String(label.prefix(typed.count)).uppercased()
        let rest = String(label.dropFirst(typed.count)).uppercased()
        return (Text(done).foregroundColor(style.foreground.opacity(0.4))
                + Text(rest).foregroundColor(style.foreground))
            .font(style.font)
            .fixedSize()
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 3).fill(style.background))
            .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
    }
}
