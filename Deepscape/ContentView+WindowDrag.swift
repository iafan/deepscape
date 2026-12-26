//
//  ContentView+WindowDrag.swift
//  Deepscape
//
//  The window-drag overlay's plumbing, factored out of ContentView. The drag band along the
//  window's top edge is a full-width strip with the visible tab pills punched out, so hover
//  and clicks reach the tabs while the empty band drags the window (see WindowDragStrip.swift).
//
//  The interactive controls live deep inside the pane tree (tab strips, URL-bar buttons, the
//  address field), while the overlay is a single window-level view — their only common ancestor
//  is the pane tree's container. So each control declares itself interactive with
//  `.titleBarInteractive(cornerRadius:)`, which publishes a `DragStripCutout` (in a shared
//  coordinate space) via `DragStripCutoutPreference`. This modifier — applied to the pane tree —
//  names that space, collects the cutouts as they bubble up, and overlays the drag strip with
//  them. The strip knows nothing about tabs or URL bars specifically; anything that can surface
//  under the window's top edge opts in the same way. Scroll-clipping (a tab scrolled out of its
//  strip) is done by the tab strip as its tabs' cutouts pass up through it, so the collection
//  here is a plain union with no per-control special cases.
//

import SwiftUI

extension View {
    /// Overlay the window-drag band across this view's top edge, with declared interactive
    /// regions punched out. Apply to the pane tree: it names the "windowContent" coordinate
    /// space the controls publish into and the overlay draws in, so a published cutout maps
    /// straight onto a hole. `menu` is the window's right-click context menu.
    func windowDragStrip(menu: NSMenu?) -> some View {
        modifier(WindowDragStripModifier(menu: menu))
    }

    /// Declare this control interactive within the window-drag band: where it surfaces under
    /// the window's top edge the strip carves a hole, so hover and clicks reach the control
    /// instead of dragging the window. Apply to any such control (a tab, a URL-bar button, the
    /// address field). `cornerRadius` shapes the cutout to match the control (a capsule tab
    /// passes half its shorter side; a rounded field passes its radius; a square button ~0).
    /// A control far from the top edge still publishes — the overlay simply clips it away.
    ///
    /// `active` gates the declaration: when false the band there is plain drag handle, as over
    /// empty background. Use it for a control with nothing to click at the moment (a disabled
    /// button).
    ///
    /// `dragsWindow` keeps the region draggable instead of carving a hole: a press that moves
    /// drags the window, and a click reaches the control as soon as the button lifts. A
    /// double-click there belongs to the control rather than expanding the window. Use it for a
    /// control that only needs clicks, not hover or drags of its own — e.g. the URL field until
    /// it's focused.
    ///
    /// `hasContextMenu` sends right-clicks to the control too. Without it they open the window
    /// menu, as over the rest of the band.
    func titleBarInteractive(cornerRadius: CGFloat, active: Bool = true,
                             dragsWindow: Bool = false,
                             hasContextMenu: Bool = false) -> some View {
        background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: DragStripCutoutPreference.self,
                    value: active ? [DragStripCutout(rect: geo.frame(in: .named("windowContent")),
                                                     cornerRadius: cornerRadius,
                                                     dragsWindow: dragsWindow,
                                                     hasContextMenu: hasContextMenu)]
                                  : []
                )
            }
        )
    }
}

/// Collects the controls' published cutouts and drives the top-edge drag overlay. Owns the
/// collected state (an extension can't), so all of the drag plumbing lives in one place.
private struct WindowDragStripModifier: ViewModifier {
    var menu: NSMenu?

    /// Published cutouts (in "windowContent" space) from every control that opted in via
    /// `.titleBarInteractive`. `reachingBand` keeps the ones that reach the drag band.
    @State private var cutouts: [DragStripCutout] = []

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                let regions = reachingBand
                WindowDragStripBar(menu: menu,
                                   holes: regions.filter { !$0.dragsWindow },
                                   instantClickRegions: regions.filter(\.dragsWindow))
            }
            // The shared space the controls publish their cutouts in and the drag overlay lives
            // in, so a cutout maps straight onto the overlay's holes.
            .coordinateSpace(name: "windowContent")
            .onPreferenceChange(DragStripCutoutPreference.self) { cutouts = $0 }
    }

    /// The overlay's interactive regions: every published cutout that reaches the drag band (the
    /// window's top `bandHeight` strip). Cutouts from controls in lower panes sit below the band
    /// and drop out here; scroll-clipping is already applied by each tab strip.
    private var reachingBand: [DragStripCutout] {
        let band = WindowDragStripBar.bandHeight
        return cutouts.filter { $0.rect.width > 0 && $0.rect.height > 0 && $0.rect.minY < band && $0.rect.maxY > 0 }
    }
}

// `DragStripCutoutPreference` and its `DragStripCutout` element type now live in
// `DragStripCutout.swift`, shared by the producers (TabBar, `.titleBarInteractive`) and the
// DeepscapePreview target.
