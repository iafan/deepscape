//
//  TabUsageDot.swift
//  Deepscape
//

import SwiftUI

/// The "recently used" dot on a tab: a filled circle whose opacity tracks how much of the last
/// hour went to the tab, relative to the busiest tab in its strip (`level`, 0…1). Laid out in a
/// square `diameter` across — the status glyphs' footprint — so it lines up with them.
struct TabUsageDot: View {
    /// The faintest a tab with any recorded use gets, so even a brief visit stays visible.
    static let minOpacity = 0.1

    var level: Double
    var diameter: CGFloat
    var color: Color

    /// Each tab's dot level from its token count, relative to the busiest tab among `tokens`
    /// (one strip's siblings), which gets 1. A tab with no tokens gets `nil`, so no dot.
    static func levels(for tokens: [Int]) -> [Double?] {
        guard let busiest = tokens.max(), busiest > 0 else { return tokens.map { _ in nil } }
        return tokens.map { $0 > 0 ? Double($0) / Double(busiest) : nil }
    }

    var body: some View {
        let clamped = min(max(level, 0), 1)
        Circle()
            .fill(color)
            .frame(width: diameter * 0.4, height: diameter * 0.4)
            .opacity(Self.minOpacity + (1 - Self.minOpacity) * clamped)
            .frame(width: diameter, height: diameter)
            .animation(.easeInOut(duration: 0.3), value: clamped)
    }
}
