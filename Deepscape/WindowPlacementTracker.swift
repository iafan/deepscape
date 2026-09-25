//
//  WindowPlacementTracker.swift
//  Deepscape
//
//  Owns one window's remembered placements (see `WindowPlacements`): records where the user
//  puts the window, and re-places it whenever the display arrangement changes. The desktop
//  half of a placement lives in `WindowPlacementTracker+Desktop.swift`.
//

import AppKit

final class WindowPlacementTracker {
    private(set) weak var window: NSWindow?
    /// Most preferred first.
    private(set) var placements: [WindowPlacement] = []
    /// Whether the window's current frame is a passing state (zoomed, full screen) that
    /// mustn't be remembered as a placement or overridden by one.
    var isTransient: () -> Bool = { false }
    /// Called whenever `placements` changes (marks the session dirty).
    private let onChange: () -> Void
    /// Set while we move the window ourselves, so our own move isn't recorded as the user's.
    private var isPlacing = false
    /// Set while a display reconfiguration settles: moves in that span are the OS's (evacuating
    /// a window off a disconnected display), which must not change the user's preference.
    private var isReconfiguring = false
    private var commitWork: DispatchWorkItem?
    private var reconcileWork: DispatchWorkItem?
    /// A pending move onto the placement's desktop (see `moveToDesktop`).
    var desktopMoveWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []

    init(window: NSWindow, onChange: @escaping () -> Void) {
        self.window = window
        self.onChange = onChange
        let nc = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            observers.append(nc.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.scheduleCommit()
            })
        }
        observers.append(nc.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.handleScreenChange() })
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    func setPlacements(_ placements: [WindowPlacement]) {
        guard placements != self.placements else { return }
        self.placements = placements
        onChange()
    }

    /// Move the window to its resolved placement (see `WindowPlacements.resolve`), on
    /// `fallback` when none of its displays is connected. A window placed by fallback also
    /// records where it landed: in front when it had no display-tied entry (a new window stays on
    /// the display it opened on), at the back otherwise (it returns once its display does).
    func place(fallback: NSScreen?) {
        guard let window, !isTransient(),
              let resolved = WindowPlacements.resolve(placements, fallback: fallback)
        else { return }
        let (placement, screen) = (resolved.placement, resolved.screen)
        let frame = placement.frame(on: screen)
        if !frame.equalTo(window.frame) {
            sessionLog("WindowPlacementTracker: placing on \(screen.localizedName) at \(NSStringFromRect(frame))")
            isPlacing = true
            window.setFrame(frame, display: true)
            isPlacing = false
        }
        if let desktop = placement.desktop {
            moveToDesktop(desktop, on: screen)
        }
        if !resolved.matched {
            record(on: screen, promote: placement.display == nil)
        }
    }

    /// Record the window's current frame as the user's choice for the display it's on. Used
    /// after the window is put at an explicit frame (a detached tab, an undo restore).
    func adoptCurrentFrame() {
        guard let screen = window?.screen else { return }
        record(on: screen, promote: true)
    }

    private func record(on screen: NSScreen, promote: Bool) {
        guard let window, screen.displayUUID != nil else { return }
        var placement = WindowPlacement(frame: window.frame, on: screen)
        // A window not yet on a desktop (just ordered in) keeps the desktop it had there.
        placement.desktop = currentDesktop(on: screen)
            ?? placements.first { $0.display == placement.display }?.desktop
        setPlacements(WindowPlacements.recording(placement, in: placements, promote: promote))
    }

    /// After a move/resize settles, record the frame for the display the window is on —
    /// promoted when the user did it. A frame larger than its screen is the OS's shrink-to-fit
    /// clamp, never a real choice, so it isn't recorded.
    private func scheduleCommit() {
        guard !isPlacing else { return }
        commitWork?.cancel()
        let promote = !isReconfiguring
        let work = DispatchWorkItem { [weak self] in
            guard let self, let window = self.window, !self.isTransient(),
                  let screen = window.screen else { return }
            let vf = screen.visibleFrame
            guard window.frame.width <= vf.width + 1, window.frame.height <= vf.height + 1 else { return }
            self.record(on: screen, promote: promote)
        }
        commitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// A display was added or removed. Once the arrangement settles, re-place the window, which
    /// returns it to a reconnected display it prefers, or keeps it where the OS evacuated it.
    private func handleScreenChange() {
        // Re-placing moves the window onto its recorded desktop, so record the one it's on
        // first; a desktop change since the last save would otherwise be undone.
        syncDesktop()
        isReconfiguring = true
        commitWork?.cancel()
        reconcileWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isReconfiguring = false
            self.place(fallback: self.window?.screen)
        }
        reconcileWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }
}
