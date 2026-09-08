//
//  WindowObstruction.swift
//  Deepscape
//
//  A region of the window that overlays (and would obscure) whatever content is drawn
//  under it — today only the traffic-light buttons in the transparent titlebar, but the
//  model is a list so future overlays can join without touching consumers.
//
//  The flow mirrors `ThemeContext`: `WindowController` resolves the window-level fact
//  (where the lights are) and publishes it; `ContentView` injects it into the SwiftUI
//  environment; leaf controls that sit at the top of the window read it through
//  `ObstructionReader`, which measures the control's own window frame, intersects it with
//  each obstruction, and hands back per-edge `ObstructionInsets`. The control then decides
//  how to absorb the overlap — the URL bar simply insets its leading edge; the tab bar can
//  mirror the inset to stay centered, trading that mirror away as tabs fill the row.
//

import SwiftUI

/// One rectangular region of the window that draws over content beneath it. `frame` is in
/// the window's base coordinate system (y-up, origin bottom-left) — the same space
/// `PaneFrameReporter` reports in, so a control's reported frame and an obstruction can be
/// intersected directly with no coordinate conversion.
struct WindowObstruction: Equatable {
    enum Kind: Equatable {
        case trafficLights
    }

    var frame: CGRect
    var kind: Kind
}

/// Per-edge overlap between a control and the window's obstructions, in points. Each value
/// is how far that edge of the control is covered — a scalar, not a rect, because a
/// horizontal (or vertical) overlap width is the same number regardless of coordinate flip,
/// so consumers can add it straight to their layout padding.
struct ObstructionInsets: Equatable {
    var leading: CGFloat = 0
    var trailing: CGFloat = 0
    var top: CGFloat = 0
    var bottom: CGFloat = 0

    static let zero = ObstructionInsets()

    var isEmpty: Bool { self == .zero }
}

extension WindowObstruction {
    /// Reduce a set of obstructions to the overlap they impose on `controlFrame` (window
    /// base coords, y-up). Each edge reports how far it is covered — measured to the
    /// obstruction's *far* edge, so a small gap at the very edge (the lights don't start at
    /// x=0) is still cleared. Every edge the obstruction hugs is reported independently: a
    /// top-left corner obstruction sets both `leading` and `top`, and the consumer picks the
    /// axis its layout cares about (a horizontal strip honors `leading`; a vertical strip
    /// honors `top`). Overlaps from multiple obstructions on the same edge take the max.
    static func resolve(controlFrame: CGRect, obstructions: [WindowObstruction]) -> ObstructionInsets {
        guard controlFrame.width > 0, controlFrame.height > 0 else { return .zero }
        var insets = ObstructionInsets.zero
        for obstruction in obstructions {
            let f = obstruction.frame
            // Both axes must overlap, else the obstruction sits entirely beside/above us.
            guard controlFrame.minX < f.maxX, f.minX < controlFrame.maxX,
                  controlFrame.minY < f.maxY, f.minY < controlFrame.maxY else { continue }
            // Horizontal: attribute to whichever side of the control the obstruction sits on.
            if f.midX < controlFrame.midX {
                insets.leading = max(insets.leading, min(controlFrame.width, f.maxX - controlFrame.minX))
            } else {
                insets.trailing = max(insets.trailing, min(controlFrame.width, controlFrame.maxX - f.minX))
            }
            // Vertical (y-up: the top edge is maxY).
            if f.midY > controlFrame.midY {
                insets.top = max(insets.top, min(controlFrame.height, controlFrame.maxY - f.minY))
            } else {
                insets.bottom = max(insets.bottom, min(controlFrame.height, f.maxY - controlFrame.minY))
            }
        }
        return insets
    }
}

private struct WindowObstructionsKey: EnvironmentKey {
    static let defaultValue: [WindowObstruction] = []
}

extension EnvironmentValues {
    /// The window's current obstructions, injected by `ContentView` from its
    /// `WindowController`. Empty when nothing overlaps content (lights hidden, full screen,
    /// or no window — e.g. in previews).
    var windowObstructions: [WindowObstruction] {
        get { self[WindowObstructionsKey.self] }
        set { self[WindowObstructionsKey.self] = newValue }
    }
}

/// Wraps a top-of-window control and tells it how much of its edges the window's
/// obstructions cover. Measures the wrapped content's window frame, intersects it with the
/// environment's obstructions, and calls `content` with the resulting `ObstructionInsets`.
/// The insets are `.zero` for any control that isn't actually under an obstruction (the
/// common case), so wrapping a control that never collides is free.
struct ObstructionReader<Content: View>: View {
    @Environment(\.windowObstructions) private var obstructions
    @State private var frameInWindow: CGRect = .zero
    @ViewBuilder let content: (ObstructionInsets) -> Content

    private var insets: ObstructionInsets {
        WindowObstruction.resolve(controlFrame: frameInWindow, obstructions: obstructions)
    }

    var body: some View {
        content(insets)
            // Reports the wrapped content's own window frame; leading/vertical padding the
            // content applies internally doesn't move this outer frame, so there's no
            // measure/relayout feedback loop.
            .background(PaneFrameReporter { frameInWindow = $0 })
    }
}
