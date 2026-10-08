//
//  HintBadgesView.swift
//  Deepscape
//
//  The letter badges of keyboard hint navigation, placed natively over a surface that can't
//  host an injected overlay (a terminal; `TerminalHintController`). Positions each
//  `HintBadgeView` at its target and hides those that no longer match the typed letters, as the
//  browser's content script does with its own badges
//  (`resources/injected-scripts/hint-navigation/script.js`).
//

import SwiftUI

struct HintBadge: Identifiable {
    let id: Int
    let label: String
    /// The top-left of the badge's target, in the overlay's (flipped) coordinates.
    let anchor: CGPoint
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
                HintBadgeView(label: badge.label, typedCount: typed.count, style: style)
                    .offset(x: max(Self.inset, badge.anchor.x - Self.nudge),
                            y: max(Self.inset, badge.anchor.y - Self.nudge))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}
