//
//  SurfaceControlStore.swift
//  Deepscape
//
//  Which surfaces have a page that a program controls over the automation socket. Each
//  `AutomationSession` records its own and drops them when it ends; the tab strip reads the store to
//  mark a controlled tab and every tab around it, as it does with `SurfaceMediaStateStore`.
//
//  A controlled page keeps working while its tab isn't showing: its timers run at full speed, it
//  isn't suspended in the middle of a command (`MemoryGuard`), and what it opens stays behind the
//  tab the user is in (`SurfaceRegistry.opensBehind`).
//

import Combine
import Foundation

final class SurfaceControlStore: ObservableObject {
    static let shared = SurfaceControlStore()
    private init() {}

    /// The sessions controlling each surface: two programs can be allowed the same tab, and one
    /// leaving doesn't end the other's control. A surface nobody controls has no entry.
    @Published private var sessions: [UUID: Set<UUID>] = [:]

    /// How many commands are at work in each page.
    private var commands: [UUID: Int] = [:]

    func isControlled(_ surfaceID: UUID) -> Bool { sessions[surfaceID] != nil }

    func add(_ surfaceID: UUID, session: UUID) {
        guard sessions[surfaceID]?.contains(session) != true else { return }
        sessions[surfaceID, default: []].insert(session)
        applyTimerSpeed(to: surfaceID)
    }

    /// Ends a session's control of everything.
    func remove(session: UUID) {
        guard sessions.values.contains(where: { $0.contains(session) }) else { return }
        let controlled = sessions.keys
        sessions = sessions.compactMapValues { controlling in
            let others = controlling.subtracting([session])
            return others.isEmpty ? nil : others
        }
        for surfaceID in controlled where !isControlled(surfaceID) {
            applyTimerSpeed(to: surfaceID)
            SurfaceRegistry.shared.coordinator(for: surfaceID)?.cancelHeldFilePicker()
        }
    }

    /// Matches the timers of a surface's page, if it has one, to whether it's controlled. A page
    /// built later gets this in `TabViewStore.wireWebSurface`.
    func applyTimerSpeed(to surfaceID: UUID) {
        SurfaceRegistry.shared.coordinator(for: surfaceID)?.wkWebView?
            .setSlowsHiddenTimers(!isControlled(surfaceID))
    }

    // MARK: - Element refs

    /// The first number free for naming an element in each surface's page (see `read-page`). Kept
    /// across pages, so a name from an earlier one can't come to mean an element of the next.
    private var nextRefs: [UUID: Int] = [:]

    func nextRef(_ surfaceID: UUID) -> Int { nextRefs[surfaceID] ?? 1 }

    func setNextRef(_ next: Int, _ surfaceID: UUID) { nextRefs[surfaceID] = next }

    // MARK: - Commands

    /// Whether a command is at work in the page.
    func isBusy(_ surfaceID: UUID) -> Bool { commands[surfaceID] != nil }

    func whileBusy<Value>(_ surfaceID: UUID, _ command: () async throws -> Value) async rethrows -> Value {
        commands[surfaceID, default: 0] += 1
        defer { commands[surfaceID] = commands[surfaceID].flatMap { $0 > 1 ? $0 - 1 : nil } }
        return try await command()
    }
}
