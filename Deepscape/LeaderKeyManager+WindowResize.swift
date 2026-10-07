//
//  LeaderKeyManager+WindowResize.swift
//  Deepscape
//
//  The window-resize gesture: while the shift layer is held (leader mode + shift), the
//  arrow keys frame the focused window at a fraction of the screen — cycling 2/3 → 1/2 →
//  1/3 on repeated presses, pinned to the edge the arrow points at, full-span on the cross
//  axis. Entering the layer frames the window where it stands, so its starting size is
//  visible before any arrow is pressed, and badges every other display with its number: that
//  digit reframes the window on that display at the same proportions, where the arrows keep
//  working. Each press only draws the target frame (the same accent border navigation uses);
//  the window is resized (and moved) to it when shift is released.
//  Dropping leader mode while shift is still held cancels — the frame is discarded and the
//  window left untouched.
//
//  This is a self-contained layer: the arrows, the initial frame, the shift-release commit,
//  and the cancel all live in `keyboard.json` (the "shift" layer — entered by the leader
//  layer's `keydown` shift, with `enter` → `window.resize.showCurrent`, `keyup` shift →
//  `window.resize.commit` and `cancel` → `window.resize.cancel`). All gesture state lives in the `WindowResizeController` captured by the command closures
//  below — nothing leaks onto `LeaderKeyManager`. Commit applies the framed size; cancel
//  (leader mode dismissed mid-gesture) discards it.
//

import AppKit

/// The edge an arrow resizes toward. Left/right fix width and span full height; up/down fix
/// height and span full width.
private enum ResizeDirection {
    case left, right, up, down

    var isHorizontal: Bool { self == .left || self == .right }
}

/// The corner a chord (e.g. up+left) frames the window into — a fixed quarter of the screen,
/// pinned to that corner. Unlike an edge direction it doesn't cycle sizes.
private enum ResizeCorner {
    case upLeft, upRight, downLeft, downRight
}

/// Owns the in-flight resize gesture: which fraction step each edge is on, the currently
/// framed target, and the preview overlay. One instance is created per app run and held
/// alive by the command closures that reference it.
private final class WindowResizeController {
    /// The screen fractions cycled through on repeated presses of the same direction.
    private static let fractions: [CGFloat] = [2.0 / 3.0, 1.0 / 2.0, 1.0 / 3.0]

    /// The panel level of the resize frame and the display badges — the navigation
    /// highlight's level; all of them hide instantly on commit.
    private static let overlayLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)

    /// How many displays a digit can target (keys 1–8) — the most any Mac drives at once.
    /// Displays past it get no badge.
    static let maxDisplays = 8

    /// The side of the square badge centered on each other display.
    private static let badgeSide: CGFloat = 96

    /// Its own overlay instance (not the navigation one), so the resize frame is fully
    /// independent of the pane-navigation highlight.
    private let overlay = PaneHighlightOverlay(level: overlayLevel, fadeOutDuration: 0)

    /// One badge overlay per display, indexed like `NSScreen.screens`, grown on demand.
    private var displayBadges: [PaneHighlightOverlay] = []

    /// The display the gesture frames the window on: the window's own, until a digit picks
    /// another (`moveToDisplay`). Nil means the window's own.
    private var targetScreen: NSScreen?

    private var lastDirection: ResizeDirection?
    private var stepIndex = 0
    /// The window and frame the next commit will apply; nil when no resize is staged, which
    /// is what makes a stray shift-tap (no arrow pressed) commit to nothing.
    private var pending: (window: NSWindow, frame: CGRect)?

    /// Frame the window at its current size as the gesture begins, in the same style as a
    /// staged target, so the size an arrow press would change from is on screen, and badge
    /// the other displays a digit can move it to. Nothing is staged: releasing shift without
    /// a key press still commits nothing.
    func showCurrent(window: NSWindow) {
        overlay.show(screenFrame: window.frame, windowFrame: window.frame, filled: true)
        showDisplayBadges(excluding: screen(for: window))
    }

    /// Handle a digit: reframe the window on display `number` (1-based, in `NSScreen.screens`
    /// order) at the proportions it has on its current display — the staged frame if an
    /// arrow already set one, else the window as it stands. Later arrows, chords and `F`
    /// frame on that display. A no-op for a missing display or the one already targeted.
    func moveToDisplay(_ number: Int, window: NSWindow) {
        let screens = NSScreen.screens
        guard screens.indices.contains(number - 1), let source = screen(for: window) else { return }
        let target = screens[number - 1]
        guard target.displayID != source.displayID else { return }

        // Map the screen region the window stands for — its frame grown back by the inset
        // `stage` takes off — so the edge gap stays the configured inset on the new display
        // rather than scaling with it.
        let inset = CGFloat(AppSettings.shared.windowInset.intValue)
        let region = (pending?.frame ?? window.frame).insetBy(dx: -inset, dy: -inset)
        let from = source.visibleFrame, to = target.visibleFrame
        let sx = to.width / from.width, sy = to.height / from.height
        var mapped = CGRect(x: to.minX + (region.minX - from.minX) * sx,
                            y: to.minY + (region.minY - from.minY) * sy,
                            width: region.width * sx, height: region.height * sy)
        // A window hanging off its display would map off the new one too; keep it on screen.
        mapped = mapped.intersection(to)
        if mapped.isEmpty { mapped = to }

        targetScreen = target
        stage(mapped, window: window)
        showDisplayBadges(excluding: target)
        sessionLog("WindowResizeController: targeting display \(number) (\(target.localizedName))")
    }

    /// The display the gesture frames on — see `targetScreen`.
    private func screen(for window: NSWindow) -> NSScreen? {
        targetScreen ?? window.screen ?? NSScreen.main
    }

    /// Badge every display but `current` with its number — a small filled frame centered on
    /// the display — so the digit that moves the window there is on screen. Only displays a
    /// digit can reach (up to `maxDisplays`) are badged, and a lone display gets none.
    private func showDisplayBadges(excluding current: NSScreen?) {
        let screens = NSScreen.screens
        while displayBadges.count < screens.count {
            displayBadges.append(PaneHighlightOverlay(level: Self.overlayLevel, fadeOutDuration: 0))
        }
        for (index, badge) in displayBadges.enumerated() {
            guard index < screens.count, index < Self.maxDisplays,
                  screens[index].displayID != current?.displayID else { badge.hide(); continue }
            let vf = screens[index].visibleFrame
            let side = Self.badgeSide
            let frame = CGRect(x: vf.midX - side / 2, y: vf.midY - side / 2, width: side, height: side)
            badge.show(screenFrame: frame, windowFrame: frame, mode: .label("\(index + 1)"), filled: true)
        }
    }

    /// Handle one arrow press: advance the cycle (or restart it when the direction changed),
    /// compute the target frame, and draw it. Does not resize the window yet.
    func cycle(_ direction: ResizeDirection, window: NSWindow) {
        if direction == lastDirection {
            stepIndex = (stepIndex + 1) % Self.fractions.count
        } else {
            lastDirection = direction
            stepIndex = 0
        }
        let fraction = Self.fractions[stepIndex]
        guard let vf = screen(for: window)?.visibleFrame else { return }

        let region: CGRect
        switch direction {
        case .left:
            let w = vf.width * fraction
            region = CGRect(x: vf.minX, y: vf.minY, width: w, height: vf.height)
        case .right:
            let w = vf.width * fraction
            region = CGRect(x: vf.maxX - w, y: vf.minY, width: w, height: vf.height)
        case .up:
            let h = vf.height * fraction
            region = CGRect(x: vf.minX, y: vf.maxY - h, width: vf.width, height: h)  // screen y-up: top edge
        case .down:
            let h = vf.height * fraction
            region = CGRect(x: vf.minX, y: vf.minY, width: vf.width, height: h)
        }

        stage(region, window: window)
    }

    /// Handle a corner chord: frame the window into a fixed screen quarter pinned to that
    /// corner. A chord press restarts the edge cycle (`lastDirection` cleared) so a following
    /// edge press begins fresh at 2/3.
    func frameCorner(_ corner: ResizeCorner, window: NSWindow) {
        guard let vf = screen(for: window)?.visibleFrame else { return }
        let w = vf.width / 2, h = vf.height / 2
        let region: CGRect
        switch corner {
        case .upLeft:    region = CGRect(x: vf.minX, y: vf.maxY - h, width: w, height: h)  // screen y-up: top edge
        case .upRight:   region = CGRect(x: vf.maxX - w, y: vf.maxY - h, width: w, height: h)
        case .downLeft:  region = CGRect(x: vf.minX, y: vf.minY, width: w, height: h)
        case .downRight: region = CGRect(x: vf.maxX - w, y: vf.minY, width: w, height: h)
        }
        lastDirection = nil
        stepIndex = 0
        stage(region, window: window)
    }

    /// Frame the window to fill the whole screen — the same expanded frame a double-click on
    /// the top strip gives (`WindowPlacement.filling`). Restarts the edge cycle like
    /// `frameCorner`.
    func frameFull(window: NSWindow) {
        guard let screen = screen(for: window) else { return }
        lastDirection = nil
        stepIndex = 0
        stage(frame: WindowPlacement.filling.frame(on: screen), window: window)
    }

    /// Inset a screen region by the window inset and stage it as the pending resize, drawing
    /// the preview. Shared by the edge cycle and the corner chords.
    private func stage(_ region: CGRect, window: NSWindow) {
        // Shrink the region on every side by the configured window inset, matching how
        // `WindowPlacement.frame(on:)` places any window — so the resized window keeps
        // the same edge gap, and the preview frame shows exactly where it will land.
        let inset = CGFloat(AppSettings.shared.windowInset.intValue)
        stage(frame: region.insetBy(dx: inset, dy: inset), window: window)
    }

    /// Stage a window frame (already inset) as the pending resize, drawing the preview.
    private func stage(frame: CGRect, window: NSWindow) {
        pending = (window, frame)
        // paneFrame == windowFrame → the border rounds all four corners (a whole-window frame);
        // filled → the translucent accent interior of a detach preview, since this frame is
        // likewise standing in for a whole window about to take that size.
        overlay.show(screenFrame: frame, windowFrame: frame, filled: true)
    }

    /// Shift released normally: resize the window to the framed size, then clear the gesture.
    func commit() {
        if let pending {
            pending.window.setFrame(pending.frame, display: true)
            sessionLog("WindowResizeController: committed \(NSStringFromRect(pending.frame))")
        }
        reset()
    }

    /// Leader mode dismissed while the gesture was in flight: discard the frame untouched.
    func cancel() {
        if pending != nil { sessionLog("WindowResizeController: cancelled resize") }
        reset()
    }

    /// Drop the preview, the badges and the cycle state, so the next gesture starts fresh at
    /// 2/3 on the window's own display.
    private func reset() {
        overlay.hide()
        for badge in displayBadges { badge.hide() }
        targetScreen = nil
        pending = nil
        lastDirection = nil
        stepIndex = 0
    }
}

extension LeaderKeyManager {
    /// The window a resize acts on: the current target's window, or — when that target is a
    /// sheet — the window it's attached to, since a sheet sizes to its content and rides
    /// along with its parent.
    func resizeTargetWindow() -> NSWindow? {
        currentPaneTarget()?.window.map(Self.sheetRoot(of:))
    }

    func registerWindowResizeCommands() {
        // The controller is retained by these closures for the app's lifetime — the gesture
        // state lives here, not on LeaderKeyManager.
        let resizer = WindowResizeController()

        func registerResize(_ id: String, _ direction: ResizeDirection) {
            registerCommand(id) { [weak self] _ in
                guard let window = self?.resizeTargetWindow() else { return }
                resizer.cycle(direction, window: window)
            }
        }
        registerResize("window.resize.left", .left)
        registerResize("window.resize.right", .right)
        registerResize("window.resize.up", .up)
        registerResize("window.resize.down", .down)

        // The digits move the frame to another display (badged by `showCurrent`), staging and
        // committing through the same path as the edges.
        for number in 1...WindowResizeController.maxDisplays {
            registerCommand("window.resize.display\(number)") { [weak self] _ in
                guard let window = self?.resizeTargetWindow() else { return }
                resizer.moveToDisplay(number, window: window)
            }
        }

        // The layer's `enter`: frame the window as it stands the moment shift goes down.
        registerCommand("window.resize.showCurrent") { [weak self] _ in
            guard let window = self?.resizeTargetWindow() else { return }
            resizer.showCurrent(window: window)
        }

        // The corner chords (up+left, …) frame a screen quarter. They stage and commit through
        // the same pending/commit path as the edges — shift-release applies, leader-drop cancels.
        func registerCorner(_ id: String, _ corner: ResizeCorner) {
            registerCommand(id) { [weak self] _ in
                guard let window = self?.resizeTargetWindow() else { return }
                resizer.frameCorner(corner, window: window)
            }
        }
        registerCorner("window.resize.upLeft", .upLeft)
        registerCorner("window.resize.upRight", .upRight)
        registerCorner("window.resize.downLeft", .downLeft)
        registerCorner("window.resize.downRight", .downRight)

        // Fill the whole screen (inset-honoring). Stages and commits through the same path.
        registerCommand("window.resize.full") { [weak self] _ in
            guard let window = self?.resizeTargetWindow() else { return }
            resizer.frameFull(window: window)
        }

        // The navigation highlight follows the window on its own (it tracks resize/move), so
        // commit just resizes the window — it needn't know a highlight is drawn around it.
        registerCommand("window.resize.commit") { _ in resizer.commit() }
        registerCommand("window.resize.cancel") { _ in resizer.cancel() }
    }
}
