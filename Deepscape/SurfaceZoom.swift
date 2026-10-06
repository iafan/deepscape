//
//  SurfaceZoom.swift
//  Deepscape
//
//  The zoom steps of View → Zoom In / Zoom Out / Actual Size, and the factor each lands on.
//  The factor is model state (`Surface.zoom`), so it is saved with the session and restored
//  with the tab; `TabViewStore.applyZoom` puts it on the live view.
//

import Foundation

enum ZoomStep {
    case zoomIn, zoomOut, reset

    static let range: ClosedRange<Double> = 0.3...5.0

    /// The factor `zoom` moves to on a surface showing `app`. A web page steps by 5%; a
    /// terminal steps its font by 1pt (see `TerminalZoom`).
    func applied(to zoom: Double, for app: TabApp) -> Double {
        if self == .reset { return 1 }
        let delta = self == .zoomIn ? 1 : -1
        if app == .terminal {
            return TerminalZoom.zoom(steppedBy: delta, from: zoom)
        }
        let next = min(max(zoom + 0.05 * Double(delta), Self.range.lowerBound), Self.range.upperBound)
        // Rounded to the step's precision, so repeated steps don't accumulate float error
        // into the saved session.
        return (next * 100).rounded() / 100
    }
}

/// A terminal's zoom as a whole-point font size. The factor is relative to the configured
/// size, but every factor resolves to an integer point size and a step moves it by 1pt.
enum TerminalZoom {
    /// The configured terminal font size, which `GhosttyConfigSync` renders into Ghostty's
    /// `font-size`; 0 when unset.
    static var baseFontSize: Int {
        SettingsStore.shared.integer(forKey: "typography.terminalFontSize")
    }

    /// The point size `zoom` renders at; nil without a configured base size.
    static func fontSize(for zoom: Double) -> Int? {
        let base = baseFontSize
        guard base > 0 else { return nil }
        return max(1, Int((Double(base) * zoom).rounded()))
    }

    /// The factor `delta` points away from `zoom`'s font size, kept within `ZoomStep.range`.
    static func zoom(steppedBy delta: Int, from zoom: Double) -> Double {
        let base = Double(baseFontSize)
        guard base > 0, let size = fontSize(for: zoom) else { return zoom }
        let lowest = max(1, Int((base * ZoomStep.range.lowerBound).rounded(.up)))
        let highest = Int((base * ZoomStep.range.upperBound).rounded(.down))
        let next = min(max(size + delta, lowest), highest)
        // Four decimals keep `fontSize(for:)` resolving back to `next` for any size Ghostty
        // allows (≤ 255pt), without a long float in the saved session.
        return (Double(next) / base * 10_000).rounded() / 10_000
    }
}

extension TabApp {
    /// Whether a tab of this kind has content to zoom: a web page, or a terminal's font.
    var isZoomable: Bool {
        switch self {
        case .browser, .plugin, .terminal: return true
        case .new, .detachedPlaceholder: return false
        }
    }
}
