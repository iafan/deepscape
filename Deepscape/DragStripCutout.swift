//
//  DragStripCutout.swift
//  Deepscape
//
//  The shared vocabulary for window-drag cutouts: a small, dependency-free value type and
//  its SwiftUI preference key. Producers publish cutouts — the tab strip (`TabBar`) for its
//  pills, and any control under the window's top edge via `.titleBarInteractive`; the
//  consumer (`WindowDragView`) punches them out of the drag band so hover and clicks reach
//  the control beneath. It lives in its own file (rather than with either side) so it can be
//  shared by both the app and the DeepscapePreview target without pulling the window stack in.
//

import SwiftUI

/// One interactive region carved out of the window-drag band: its rect (in the shared
/// "windowContent" space) and the corner radius of its shape, so the cutout matches the
/// control it exposes — a capsule tab (radius = half its shorter side), a rounded address
/// field, or a near-square nav button. Hit-testing and the drawn cutout share this radius.
/// Any control that can surface under the window's top edge declares one via
/// `.titleBarInteractive(cornerRadius:)`; the strip knows nothing about who published it.
struct DragStripCutout: Equatable {
    var rect: CGRect
    var cornerRadius: CGFloat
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
