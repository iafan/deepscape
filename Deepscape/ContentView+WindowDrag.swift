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
//  strip) is done locally by the tab strip before it publishes, so the collection here is a
//  plain union with no per-control special cases.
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
    /// `active` gates the cutout: when false no hole is carved, so the band there stays a drag
    /// handle (and a click is forwarded beneath via the strip's click-through). Use it for a
    /// control that should only claim the band under a condition — e.g. the URL field carving
    /// out only while focused, so the first click still reaches it to focus, and text
    /// selection/cursor placement then interact natively.
    func titleBarInteractive(cornerRadius: CGFloat, active: Bool = true) -> some View {
        background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: DragStripCutoutPreference.self,
                    value: active ? [DragStripCutout(rect: geo.frame(in: .named("windowContent")),
                                                     cornerRadius: cornerRadius)]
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
    /// `.titleBarInteractive`. `holes` keeps the ones that reach the drag band.
    @State private var cutouts: [DragStripCutout] = []

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                WindowDragStripBar(menu: menu, holes: holes)
            }
            // The shared space the controls publish their cutouts in and the drag overlay lives
            // in, so a cutout maps straight onto the overlay's holes.
            .coordinateSpace(name: "windowContent")
            .onPreferenceChange(DragStripCutoutPreference.self) { cutouts = $0 }
    }

    /// The overlay's holes: every published cutout that reaches the drag band (the window's top
    /// `bandHeight` strip). Cutouts from controls in lower panes sit below the band and drop out
    /// here; scroll-clipping is already applied by each tab strip before publishing.
    private var holes: [DragStripCutout] {
        let band = WindowDragStripBar.bandHeight
        return cutouts.filter { $0.rect.width > 0 && $0.rect.height > 0 && $0.rect.minY < band && $0.rect.maxY > 0 }
    }
}

/// Interactive-region cutouts published by controls under the window's top edge (via
/// `.titleBarInteractive`), aggregated across the whole window in the shared "windowContent"
/// space. The drag overlay punches each one out of its band so hover and clicks reach the
/// control; cutouts away from the top band are clipped away by the overlay.
struct DragStripCutoutPreference: PreferenceKey {
    static var defaultValue: [DragStripCutout] = []
    static func reduce(value: inout [DragStripCutout], nextValue: () -> [DragStripCutout]) {
        value.append(contentsOf: nextValue())
    }
}
