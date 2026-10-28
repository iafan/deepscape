//
//  TabUsageIndicator.swift
//  Deepscape
//

import SwiftUI

/// The "recently used" mark on a tab: a faint circle outline overdrawn by an opaque arc centered
/// on 3 o'clock and growing equally both ways, whose length is the tab's share of the time
/// recorded across its strip (`level`, 0…1 → 0…360°). Laid out in a square `diameter` across —
/// the status glyphs' footprint — so it lines up with them.
struct TabUsageIndicator: View {
    /// The outline's opacity: enough to show the full circle the arc measures against without
    /// competing with the arc itself.
    static let outlineOpacity = 0.35
    /// Shared by the outline and the arc so the arc lies exactly on the outline.
    static let lineWidth: CGFloat = 1.5

    var level: Double
    var diameter: CGFloat
    var color: Color

    /// Steps a level is rounded to: 3° each, about the finest change visible on a ring this
    /// small. Rounding lets a strip skip redrawing when a token moves no arc visibly (see
    /// `TabStripView.refreshUsageLevels`).
    static let levelSteps = 120.0

    /// Each tab's level: its share of the total among `tokens` (one strip's siblings), so the
    /// strip's arcs add up to a full circle, rounded to `levelSteps`. A tab with no tokens gets
    /// `nil`, so no mark.
    static func levels(for tokens: [Int]) -> [Double?] {
        let total = tokens.reduce(0, +)
        guard total > 0 else { return tokens.map { _ in nil } }
        return tokens.map {
            $0 > 0 ? (Double($0) / Double(total) * levelSteps).rounded() / levelSteps : nil
        }
    }

    var body: some View {
        let clamped = min(max(level, 0), 1)
        let size = diameter * 0.5
        // Inset by half the line so the stroke stays inside the frame, like `strokeBorder`.
        let ring = Circle().inset(by: Self.lineWidth / 2)
        ZStack {
            ring.stroke(color.opacity(Self.outlineOpacity), lineWidth: Self.lineWidth)
            // `trim` can't wrap past the path's start at 3 o'clock, so the arc is trimmed evenly
            // around the halfway point (9 o'clock) and turned half a circle to center it on 3.
            ring.trim(from: 0.5 - clamped / 2, to: 0.5 + clamped / 2)
                .stroke(color, lineWidth: Self.lineWidth)
                .rotationEffect(.degrees(180))
        }
        .frame(width: size, height: size)
        .frame(width: diameter, height: diameter)
        .animation(.easeInOut(duration: 0.3), value: clamped)
    }
}
