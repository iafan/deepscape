//
//  WindowDragStrip.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

// `DragStripCutout` (the value type this strip consumes) lives in `DragStripCutout.swift`,
// so it can be shared with the producers and the DeepscapePreview target.

struct WindowDragStrip: NSViewRepresentable {
    var menu: NSMenu?
    /// Regions to punch out of the strip (band coordinate space) — see `WindowDragView.holes`.
    var holes: [DragStripCutout] = []
    /// Draggable regions with instant clicks — see `WindowDragView.instantClickRegions`.
    var instantClickRegions: [DragStripCutout] = []
    /// Reports the pointer's proximity to the top edge over the draggable region (band minus
    /// holes) back to SwiftUI: 1 at the edge, 0 at the band bottom / over a hole / off-band.
    var onProximityChanged: ((CGFloat) -> Void)?

    func makeNSView(context: Context) -> WindowDragView {
        let view = WindowDragView()
        view.contextMenu = menu
        view.onProximityChanged = onProximityChanged
        view.holes = holes
        view.instantClickRegions = instantClickRegions
        return view
    }

    func updateNSView(_ nsView: WindowDragView, context: Context) {
        nsView.contextMenu = menu
        nsView.onProximityChanged = onProximityChanged
        nsView.holes = holes
        nsView.instantClickRegions = instantClickRegions
    }
}

/// The top drag band with the interactive regions cut out of it: a full-band rectangle
/// plus each hole wound in the opposite direction, so under either fill rule the holes
/// read as cutouts (they subtract from the band). Used to render the band (the debug fill
/// and the hover highlight mask); the interactive transparency over holes is handled in
/// `WindowDragView.hitTest`, not by this shape. Holes are given in the band's own coordinate
/// space (its top-left origin), which equals the shared "windowContent" space the cutouts
/// are published in.
struct HolePunchedBand: Shape {
    /// Full cutout rects (not clipped to the band), each with its corner radius, so the cutout
    /// matches the control exactly even though the band only covers the control's top portion
    /// (the extra is clipped away when the shape is drawn).
    var holes: [DragStripCutout]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        for hole in holes { hole.addPath(to: &path) }
        return path
    }

    /// Even-odd, so the rounded-rect subpaths punch holes in the outer band regardless of winding.
    static let fillStyle = FillStyle(eoFill: true)
}

// The `DragStripCutout` geometry helpers (`effectiveRadius`, `addPath`, `contains`) live in
// `DragStripCutout.swift`, shared by this band and the tab-drag overlay.

/// The full-width strip along the window's top edge used to drag the window.
/// Highlights a thin bar along its top edge on hover, matching the split-pane
/// dividers, and exposes the window's context menu on right-click.
///
/// Its interactive geometry is the top band **minus** the declared interactive regions: where
/// a control sits under the band a hole is punched, so hover and clicks fall through to the
/// control instead of the strip. `holes` come from `DragStripCutoutPreference` (see
/// ContentView+WindowDrag), already in this band's coordinate space.
struct WindowDragStripBar: View {
    var menu: NSMenu?
    /// Interactive regions under the band, punched out of the drag region.
    var holes: [DragStripCutout] = []
    /// Regions that stay draggable but pass a click on without the double-click wait.
    var instantClickRegions: [DragStripCutout] = []
    /// Pointer proximity to the top edge (1 at the edge, 0 at the band bottom / over a hole /
    /// off-band), reported by `WindowDragView`. Drives the highlight's opacity.
    @State private var proximity: CGFloat = 0

    /// Height of the drag band along the window's top edge. Shared so ContentView clips
    /// the published tab rects to the same band the shape cuts them out of.
    static let bandHeight: CGFloat = 40

    /// The top-edge glow's opacity for the current pointer position, per the "Top edge glow"
    /// setting: `none` never shows it, `simple` shows it at full strength whenever the pointer
    /// is over the draggable band, `proximity` (default) fades it in as the pointer nears the
    /// very top edge. Falls back to proximity for any unknown value.
    private var glowOpacity: CGFloat {
        switch AppSettings.shared.topEdgeGlow.stringValue {
        case "none": return 0
        case "simple": return proximity > 0 ? 1 : 0
        default: return proximity
        }
    }

    var body: some View {
        let shape = HolePunchedBand(holes: holes)
        // No SwiftUI `.onHover`/`.contentShape` here: either would give this overlay a
        // full-band hover region that occludes the tab's own hover and lights the strip over
        // holes. Instead WindowDragView reports proximity (hole-aware) and its `hitTest` makes
        // the strip transparent over holes, so the tab beneath gets hover + clicks naturally.
        WindowDragStrip(menu: menu, holes: holes, instantClickRegions: instantClickRegions,
                        onProximityChanged: { proximity = $0 })
            .frame(height: Self.bandHeight)
            // When the "Visualize draggable area and drag overlays" debug setting is on, paint
            // the draggable region a semitransparent blue so the pill cutouts are visible (the
            // holes show through as gaps in the blue band). Clipped to the band, since each
            // capsule extends below it (the pill is taller than the band).
            .overlay {
                if AppSettings.shared.visualizeDragAreas.boolValue {
                    shape.fill(Color.blue.opacity(0.3), style: HolePunchedBand.fillStyle)
                        .clipped()
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                // Hover highlight: a 2pt bar along the top edge, painted continuously across the
                // whole window edge (over the cutouts too — it's a visual-only, click-through
                // layer) and fading to transparent at the left/right window edges.
                FadingLine(
                    axis: .horizontal,
                    color: AppSettings.shared.globalTheme.color("colors.selectionBg"),
                    // Twice the dividers' fade — a longer taper across the wide window edge.
                    fade: 48
                    // No `holes:` here: the top-edge line paints continuously across the whole
                    // window edge, including over the cutouts. It's a purely visual, click-through
                    // layer (`.allowsHitTesting(false)`), so painting over a cutout doesn't affect
                    // the interactivity the cutout grants the control beneath.
                )
                .frame(height: 2)
                // Opacity follows the "Top edge glow" setting (off / full-on / proximity ramp);
                // the short animation smooths the ramp and fades the bar in/out on enter/leave.
                .opacity(glowOpacity)
                .animation(.easeInOut(duration: 0.1), value: glowOpacity)
                .allowsHitTesting(false)
            }
    }
}
