//
//  TabTypeSelectorMetrics.swift
//  Deepscape
//
//  How the tab type selector (`TabTypeSelector`) fits the pane it's in.
//

import CoreGraphics

/// The selector's sizes for a given pane. As a pane narrows, the gaps between the buttons close
/// first, then the buttons' own padding, both smoothly; the icons and text change size in one
/// step, so they don't wobble while a divider is dragged.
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
    let buttonWidth: CGFloat
    let buttonGap: CGFloat
    let privacyBadge: PrivacyBadge
    let searchWidth: CGFloat
    /// How far above the buttons' center the app search sits.
    let searchRise: CGFloat

    fileprivate static let buttonCount: CGFloat = 3

    init(size: CGSize, privacyMode: Bool = false) {
        let scale = Self.scale(for: size, privacyMode: privacyMode)
        self.scale = scale

        let gap = (size.width - Self.buttonCount * scale.buttonWidths.upperBound) / (Self.buttonCount - 1)
        buttonGap = gap.clamped(to: scale.buttonGaps)
        let width = (size.width - (Self.buttonCount - 1) * buttonGap) / Self.buttonCount
        buttonWidth = width.clamped(to: scale.buttonWidths)

        privacyBadge = privacyMode ? Self.privacyBadge(for: size, scale: scale) : .hidden

        searchWidth = (size.width - 24).clamped(to: 0...280)
        let halfField: CGFloat = 14
        let margin: CGFloat = 8
        var rise = min(60, size.height / 2 - halfField - margin)
        if privacyBadge != .hidden {
            rise = min(rise, scale.buttonHeight / 2 + scale.badgeSpacing - halfField - margin)
        }
        searchRise = max(0, rise)
    }

    /// The largest scale whose tightest layout fits. A privacy window's regular scale leaves
    /// room for the whole marker, so the buttons shrink before the marker loses anything.
    private static func scale(for size: CGSize, privacyMode: Bool) -> Scale {
        let regularHeight = Scale.regular.buttonHeight
            + (privacyMode ? Scale.regular.badgeSpacing + Scale.regular.badgeHeight : 0)
        if size.width >= Scale.regular.minWidth, size.height >= regularHeight { return .regular }
        if size.width >= Scale.small.minWidth, size.height >= Scale.small.buttonHeight { return .small }
        return .iconOnly
    }

    private static func privacyBadge(for size: CGSize, scale: Scale) -> PrivacyBadge {
        let room = size.height - scale.buttonHeight - scale.badgeSpacing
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

    var badgeIconSize: CGFloat { self == .regular ? 80 : 48 }
    var badgeTextSpacing: CGFloat { 12 }
    /// Between the privacy marker and the buttons.
    var badgeSpacing: CGFloat { self == .regular ? 52 : 24 }

    /// The marker's whole height: its icon and a 16pt line of text.
    var badgeHeight: CGFloat { badgeIconSize + badgeTextSpacing + 16 }
    /// Room for the marker's text on one line.
    fileprivate static let badgeTextWidth: CGFloat = 170
    fileprivate var minWidth: CGFloat {
        let count = TabTypeSelectorMetrics.buttonCount
        return count * buttonWidths.lowerBound + (count - 1) * buttonGaps.lowerBound
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
