//
//  TabTypeSelectorMetrics.swift
//  Deepscape
//
//  How the tab type selector (`TabTypeSelector`) fits the pane it's in.
//

import CoreGraphics

/// The selector's sizes for a given pane. As a pane narrows, the gaps between the buttons close
/// smoothly (`lineWidths`), then the buttons go from one line to a 2×2 grid, keeping the closed gaps.
/// From there on the two columns draw together as fast as the pane narrows (`gridWidths`), which keeps
/// the room at its sides, and when they can't any further the icons and text get smaller. Those
/// change size in steps, so they don't wobble while a divider is dragged.
struct TabTypeSelectorMetrics: Equatable {
    enum Scale {
        case regular
        /// Smaller icons and text.
        case small
        /// Small icons with their key badges and no labels.
        case iconOnly
    }

    /// What the privacy marker shows; a short pane has room for less of it.
    enum PrivacyBadge {
        case iconAndText, icon, hidden
    }

    let scale: Scale
    /// How many buttons are side by side: all of them, or two.
    let columns: Int
    let buttonWidth: CGFloat
    let buttonGap: CGFloat
    let privacyBadge: PrivacyBadge
    let searchWidth: CGFloat
    /// How far above the buttons' center the search sits.
    let searchRise: CGFloat

    static let buttonCount = 4

    /// The pane widths over which the gaps of one full-size line go from closed to open. A narrower
    /// pane gets a grid.
    private static let lineWidths: ClosedRange<CGFloat> = 450...600

    /// The least room between the buttons and the pane's edges.
    private static let edgeRoom: CGFloat = 12

    /// The height of all the buttons.
    var buttonsHeight: CGFloat { Self.buttonsHeight(scale, columns: columns) }

    init(size: CGSize, privacyMode: Bool = false) {
        let (scale, columns) = Self.arrangement(for: size, privacyMode: privacyMode)
        self.scale = scale
        self.columns = columns

        let count = CGFloat(columns)
        buttonGap = Self.buttonGap(scale, columns: columns, width: size.width)
        let width = columns == Self.buttonCount
            ? (size.width - 2 * Self.edgeRoom - (count - 1) * buttonGap) / count
            : scale.buttonWidths.upperBound - (scale.gridWidths.upperBound - size.width)
        buttonWidth = width.clamped(to: scale.buttonWidths)

        let buttonsHeight = Self.buttonsHeight(scale, columns: columns)
        privacyBadge = privacyMode
            ? Self.privacyBadge(for: size, scale: scale, buttonsHeight: buttonsHeight) : .hidden

        searchWidth = (size.width - 24).clamped(to: 0...280)
        let halfField: CGFloat = 14
        let margin: CGFloat = 8
        var rise = min(60, size.height / 2 - halfField - margin)
        if privacyBadge != .hidden {
            rise = min(rise, buttonsHeight / 2 + scale.badgeSpacing - halfField - margin)
        }
        searchRise = max(0, rise)
    }

    private static func buttonGap(_ scale: Scale, columns: Int, width: CGFloat) -> CGFloat {
        let gaps = scale.buttonGaps
        guard columns == buttonCount else { return gaps.lowerBound }
        if scale == .regular {
            let openness = (width - lineWidths.lowerBound) / (lineWidths.upperBound - lineWidths.lowerBound)
            return (gaps.lowerBound + openness * (gaps.upperBound - gaps.lowerBound)).clamped(to: gaps)
        }
        let count = CGFloat(columns)
        return ((width - 2 * edgeRoom - count * scale.buttonWidths.upperBound) / (count - 1)).clamped(to: gaps)
    }

    /// The first arrangement whose tightest layout fits. A privacy window's regular scale leaves
    /// room for the whole marker, so the buttons shrink before the marker loses anything.
    private static func arrangement(for size: CGSize, privacyMode: Bool) -> (Scale, columns: Int) {
        for scale in [Scale.regular, .small, .iconOnly] {
            // A narrow pane too short for the full-size grid still gets a full-size line if it can.
            let prefersGrid = scale == .regular && size.width < lineWidths.lowerBound
            for columns in prefersGrid ? [2, buttonCount] : [buttonCount, 2] {
                let marker = privacyMode && scale == .regular ? scale.badgeSpacing + scale.badgeHeight : 0
                // The marker and the smallest icons take the room at the top and bottom when they need it.
                let room = privacyMode || scale == .iconOnly ? 0 : 2 * edgeRoom
                if size.width >= minWidth(scale, columns: columns),
                   size.height >= buttonsHeight(scale, columns: columns) + marker + room {
                    return (scale, columns)
                }
            }
        }
        return (.iconOnly, size.width >= size.height ? buttonCount : 2)
    }

    private static func minWidth(_ scale: Scale, columns: Int) -> CGFloat {
        guard columns == buttonCount else { return scale.gridWidths.lowerBound }
        let count = CGFloat(columns)
        return count * scale.buttonWidths.lowerBound + (count - 1) * scale.buttonGaps.lowerBound + 2 * edgeRoom
    }

    private static func buttonsHeight(_ scale: Scale, columns: Int) -> CGFloat {
        let rows = CGFloat(buttonCount / columns)
        return rows * scale.buttonHeight + (rows - 1) * scale.rowGap
    }

    private static func privacyBadge(for size: CGSize, scale: Scale, buttonsHeight: CGFloat) -> PrivacyBadge {
        let room = size.height - buttonsHeight - scale.badgeSpacing
        if room >= scale.badgeHeight, size.width >= Scale.badgeTextWidth { return .iconAndText }
        return room >= scale.badgeIconSize ? .icon : .hidden
    }
}

extension TabTypeSelectorMetrics.Scale {
    var iconSize: CGFloat { self == .regular ? 36 : 26 }
    var labelFontSize: CGFloat { self == .regular ? 14 : 11 }
    var showsLabels: Bool { self != .iconOnly }
    /// Between a button's icon, label and key badge.
    var buttonSpacing: CGFloat { self == .regular ? 8 : 6 }

    var buttonHeight: CGFloat {
        switch self {
        case .regular: 100
        case .small: 72
        case .iconOnly: 52
        }
    }

    /// From just clearing the widest content ("Terminal", or the icon alone) to roomy.
    var buttonWidths: ClosedRange<CGFloat> {
        switch self {
        case .regular: 68...100
        case .small: 48...68
        case .iconOnly: 36...48
        }
    }

    var buttonGaps: ClosedRange<CGFloat> {
        switch self {
        case .regular: 8...32
        case .small: 4...8
        case .iconOnly: 0...8
        }
    }

    /// The pane widths a grid of this size is for. Its columns start to draw together at the upper one.
    var gridWidths: ClosedRange<CGFloat> {
        switch self {
        case .regular: 192...240
        case .small: 150...190
        case .iconOnly: 72...148
        }
    }

    /// Between the two lines of a grid.
    var rowGap: CGFloat {
        switch self {
        case .regular: 16
        case .small: 8
        case .iconOnly: 4
        }
    }

    var badgeIconSize: CGFloat { self == .regular ? 80 : 48 }
    var badgeTextSpacing: CGFloat { 12 }
    /// Between the privacy marker and the buttons.
    var badgeSpacing: CGFloat { self == .regular ? 52 : 24 }

    /// The marker's whole height: its icon and a 16pt line of text.
    var badgeHeight: CGFloat { badgeIconSize + badgeTextSpacing + 16 }
    /// Room for the marker's text on one line.
    fileprivate static let badgeTextWidth: CGFloat = 170
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
