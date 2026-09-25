//
//  WindowPlacementTracker+Desktop.swift
//  Deepscape
//
//  The desktop (Space) half of a placement: which desktop of its display the window sits on,
//  recorded by UUID and restored through the private `Desktops` calls. AppKit can only open a
//  window on the display's current desktop, so a window returning to another one is moved there
//  once it's on screen — without switching the user to that desktop.
//

import AppKit

extension WindowPlacementTracker {
    /// The window server assigns a just-ordered-in window its desktop asynchronously (~50ms);
    /// a move issued before that is overwritten by it, so the move waits up to this long.
    private static let desktopAssignmentTimeout: TimeInterval = 2

    /// The UUID of the desktop the window is on, when that desktop belongs to `screen`. Nil for
    /// a window on no desktop yet, on every desktop, or in a full-screen space.
    func currentDesktop(on screen: NSScreen) -> String? {
        guard let window else { return nil }
        let spaceIDs = Desktops.spaceIDs(forWindow: window.windowNumber)
        guard spaceIDs.count == 1,
              let desktop = Desktops.all().first(where: { $0.spaceID == spaceIDs[0] }),
              !desktop.isFullscreen, !desktop.uuid.isEmpty,
              desktop.belongs(toDisplay: screen.displayUUID)
        else { return nil }
        return desktop.uuid
    }

    /// Record the window's current desktop on the placement for the display it's on. Moving a
    /// window to another desktop (Mission Control, a drag across desktops) changes neither its
    /// frame nor its screen, so no move/resize notification records it. Called wherever the
    /// placements are about to be relied on: `currentWindowConfig` (saving, export) and
    /// `handleScreenChange` (re-placing).
    func syncDesktop() {
        guard let window, !isTransient(), let screen = window.screen,
              let desktop = currentDesktop(on: screen),
              let index = placements.firstIndex(where: { $0.display == screen.displayUUID }),
              placements[index].desktop != desktop
        else { return }
        var updated = placements
        updated[index].desktop = desktop
        setPlacements(updated)
    }

    /// Move the window onto desktop `uuid` of `screen`, once the window server has given the
    /// window its initial desktop. A desktop that no longer exists (deleted, or its display's
    /// desktops merged away) leaves the window where it is.
    func moveToDesktop(_ uuid: String, on screen: NSScreen) {
        desktopMoveWork?.cancel()
        attemptDesktopMove(uuid, display: screen.displayUUID,
                           deadline: Date().addingTimeInterval(Self.desktopAssignmentTimeout))
    }

    private func attemptDesktopMove(_ uuid: String, display: String?, deadline: Date) {
        guard let window, !window.collectionBehavior.contains(.canJoinAllSpaces) else { return }
        guard let target = Desktops.all().first(where: {
            $0.uuid == uuid && !$0.isFullscreen && $0.belongs(toDisplay: display)
        }) else {
            sessionLog("WindowPlacementTracker: desktop \(uuid) not found on display \(display ?? "nil"), staying put")
            return
        }
        let spaceIDs = Desktops.spaceIDs(forWindow: window.windowNumber)
        if spaceIDs == [target.spaceID] { return }
        if spaceIDs.isEmpty {
            guard Date() < deadline else {
                sessionLog("WindowPlacementTracker: window never got a desktop, not moving it to \(uuid)")
                return
            }
            let work = DispatchWorkItem { [weak self] in
                self?.attemptDesktopMove(uuid, display: display, deadline: deadline)
            }
            desktopMoveWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: work)
            return
        }
        Desktops.moveWindow(window.windowNumber, toSpace: target.spaceID)
        sessionLog("WindowPlacementTracker: moved window to Desktop \(target.number) {\(uuid)}")
    }
}
