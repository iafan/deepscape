//
//  ContentView+WindowDrag.swift
//  Deepscape
//
//  The window-drag overlay's plumbing, factored out of ContentView. The drag band along the
//  window's top edge is a full-width strip with the visible tab pills punched out, so hover
//  and clicks reach the tabs while the empty band drags the window (see WindowDragStrip.swift).
//
//  The tab rects live deep inside the pane tree (one strip per pane), while the overlay is a
//  single window-level view — their only common ancestor is the pane tree's container. So each
//  strip publishes, via preferences, its pill rects (`TabHoleFramePreference`) and scroll
//  viewport (`TabStripViewportPreference`) in a shared coordinate space; this modifier — applied
//  to the pane tree — names that space, collects the published values as they bubble up, and
//  overlays the drag strip with the assembled cutouts.
//

import SwiftUI

extension View {
    /// Overlay the window-drag band across this view's top edge, with the visible tab pills
    /// punched out. Apply to the pane tree: it names the "windowContent" coordinate space the
    /// strips publish into and the overlay draws in, so a published pill rect maps straight
    /// onto a cutout. `menu` is the window's right-click context menu.
    func windowDragStrip(menu: NSMenu?) -> some View {
        modifier(WindowDragStripModifier(menu: menu))
    }
}

/// Collects the tab strips' published rects and drives the top-edge drag overlay. Owns the
/// collected state (an extension can't), so all of the drag plumbing lives in one place.
private struct WindowDragStripModifier: ViewModifier {
    var menu: NSMenu?

    /// Published tab-pill rects (in "windowContent" space) from every strip, and each strip's
    /// scroll viewport. `holes` combines them: pills that reach the drag band, each clipped to
    /// its strip's viewport so scrolled-away pills drop out.
    @State private var tabPillFrames: [CGRect] = []
    @State private var tabStripViewports: [CGRect] = []

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                WindowDragStripBar(menu: menu, holes: holes)
            }
            // The shared space the tab strips publish their rects in and the drag overlay lives
            // in, so a tab rect maps straight onto the overlay's cutouts.
            .coordinateSpace(name: "windowContent")
            .onPreferenceChange(TabHoleFramePreference.self) { tabPillFrames = $0 }
            .onPreferenceChange(TabStripViewportPreference.self) { tabStripViewports = $0 }
    }

    /// The overlay's pill cutouts: each published pill that reaches the drag band (the window's
    /// top `bandHeight` strip), clipped to the scroll viewport of the strip it belongs to — so a
    /// pill scrolled out of view punches no hole and a partly-scrolled one is trimmed to what's
    /// visible. The pill keeps its natural height (viewports are taller than pills, so clipping
    /// is horizontal), preserving the capsule corner radius the overlay draws.
    private var holes: [CGRect] {
        let band = WindowDragStripBar.bandHeight
        return tabPillFrames.compactMap { pill in
            guard pill.width > 0, pill.height > 0, pill.minY < band, pill.maxY > 0 else { return nil }
            // Panes (and their strips) are disjoint, so a pill overlaps at most one viewport —
            // its own. Drop a pill whose strip viewport hasn't been reported yet.
            guard let viewport = tabStripViewports.first(where: { $0.intersects(pill) }) else { return nil }
            let visible = pill.intersection(viewport)
            guard !visible.isNull, visible.width > 0, visible.height > 0 else { return nil }
            return visible
        }
    }
}
