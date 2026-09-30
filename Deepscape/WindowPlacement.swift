//
//  WindowPlacement.swift
//  Deepscape
//
//  Where a window sits on a display, and the rules for choosing among the placements a window
//  remembers. Deepscape windows are non-movable (so tab-strip drags don't move them), which
//  leaves macOS unable to manage their positions across display changes — so these rules stand
//  in for it: each window keeps one placement per display it has lived on, most preferred first.
//

import AppKit

/// One remembered position of a window on one display. `x`/`y` offset the window's slot from
/// the top-left of the display's visible frame and `width`/`height` size it; the window itself
/// sits inside the slot, inset by the `windowInset` setting. Written as percentages of the
/// visible frame; any `DimensionValue` is accepted on read. A missing field takes the default
/// window geometry from settings.
struct WindowPlacement: Codable, Equatable {
    /// The display's UUID (`NSScreen.displayUUID`). Absent means the entry is tied to no
    /// display: it never matches a connected one, so it applies only as the fallback.
    var display: String?
    /// The UUID of the desktop (Space) the window sits on on that display (`Desktop.uuid`).
    /// Absent, or naming a desktop that no longer exists, leaves the window on the display's
    /// current desktop.
    var desktop: String?
    var x: DimensionValue?
    var y: DimensionValue?
    var width: DimensionValue?
    var height: DimensionValue?
}

extension WindowPlacement {
    /// Percentages keep 3 decimal places: finer than a point on any display.
    private static func roundedPercent(_ value: CGFloat, of dimension: CGFloat) -> DimensionValue {
        guard dimension > 0 else { return .percent(0) }
        return .percent((Double(value / dimension) * 100 * 1000).rounded() / 1000)
    }

    /// The window frame (screen coordinates) this placement gives a window on `screen`. The
    /// slot is kept within the visible frame, so geometry recorded on a larger display (or
    /// written in points) never strands a window off-screen.
    func frame(on screen: NSScreen) -> NSRect {
        let s = AppSettings.shared
        let vf = screen.visibleFrame
        let w = min((width ?? .percent(Double(s.defaultWindowWidth.intValue))).resolve(relativeTo: vf.width), vf.width)
        let h = min((height ?? .percent(Double(s.defaultWindowHeight.intValue))).resolve(relativeTo: vf.height), vf.height)
        let dx = (x ?? .percent(Double(s.defaultWindowX.intValue))).resolve(relativeTo: vf.width)
        let dy = (y ?? .percent(Double(s.defaultWindowY.intValue))).resolve(relativeTo: vf.height)
        let originX = min(max(vf.minX + dx, vf.minX), vf.maxX - w)
        let originY = min(max(vf.maxY - dy - h, vf.minY), vf.maxY - h)
        let inset = CGFloat(s.windowInset.intValue)
        return NSRect(x: originX, y: originY, width: w, height: h).insetBy(dx: inset, dy: inset)
    }

    /// The window's expanded state: filling its display's visible frame. Kept as percentages,
    /// like every placement, so a window re-placed after a resolution change still matches it.
    static let filling = WindowPlacement(x: .percent(0), y: .percent(0),
                                         width: .percent(100), height: .percent(100))

    /// Whether this placement puts the window at `filling`'s geometry, whatever its display.
    var isFilling: Bool {
        (x, y, width, height) == (Self.filling.x, Self.filling.y, Self.filling.width, Self.filling.height)
    }

    /// The placement that reproduces `frame` on `screen` — the inverse of `frame(on:)`.
    init(frame: NSRect, on screen: NSScreen) {
        let vf = screen.visibleFrame
        let inset = CGFloat(AppSettings.shared.windowInset.intValue)
        let slot = frame.insetBy(dx: -inset, dy: -inset)
        self.init(
            display: screen.displayUUID,
            x: Self.roundedPercent(slot.minX - vf.minX, of: vf.width),
            y: Self.roundedPercent(vf.maxY - slot.maxY, of: vf.height),
            width: Self.roundedPercent(slot.width, of: vf.width),
            height: Self.roundedPercent(slot.height, of: vf.height)
        )
    }
}

/// The list rules over a window's placements (most preferred first).
enum WindowPlacements {
    /// A window remembers at most this many placements; the least preferred drops.
    static let limit = 4

    /// The placement to put a window at, and the screen to put it on: the first entry whose
    /// display is connected; otherwise the first entry (or the default geometry, for an empty
    /// list) on `fallback`. `matched` tells whether a remembered display was found.
    static func resolve(_ placements: [WindowPlacement], fallback: NSScreen?)
        -> (placement: WindowPlacement, screen: NSScreen, matched: Bool)? {
        let screens = NSScreen.screens
        for placement in placements {
            guard let display = placement.display,
                  let screen = screens.first(where: { $0.displayUUID == display }) else { continue }
            return (placement, screen, true)
        }
        guard let screen = fallback ?? NSScreen.main ?? screens.first else { return nil }
        return (placements.first ?? WindowPlacement(), screen, false)
    }

    /// `placements` with `placement` recorded for its display. A promoted entry moves to the
    /// front (the user put the window there); otherwise it keeps its rank, or joins at the back
    /// when new (the OS moved the window, so the user's preference is unchanged). Entries tied to
    /// no display are authored defaults that a real position supersedes, so they're dropped.
    static func recording(_ placement: WindowPlacement, in placements: [WindowPlacement],
                          promote: Bool) -> [WindowPlacement] {
        var list = placements.filter { $0.display != nil }
        if let index = list.firstIndex(where: { $0.display == placement.display }) {
            if promote {
                list.remove(at: index)
                list.insert(placement, at: 0)
            } else {
                list[index] = placement
            }
        } else if promote {
            list.insert(placement, at: 0)
        } else {
            list.append(placement)
        }
        return Array(list.prefix(limit))
    }
}
