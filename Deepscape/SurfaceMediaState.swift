//
//  SurfaceMediaState.swift
//  Deepscape
//
//  The single source of truth for what each surface is doing with media — microphone,
//  camera, and audio playback — keyed by surface id. `SurfaceMediaObserver` is the only
//  writer; everything else derives from it:
//    - the tab strip reads it to draw the mic/camera/audio icons on a surface's own tab and,
//      unioned over descendants, on each ancestor group tab (computed on read, like the
//      attention ring — see `TabStripView`);
//    - the display-sleep assertion is driven from the capture subset (`anyCapturing`).
//
//  Only *active* surfaces have an entry (absent == idle), so the map stays tiny and multiple
//  concurrent capturers/players are handled with no special-casing.
//

import Combine
import Foundation

/// What a single surface is currently doing with media. Value type; the store holds one per
/// active surface.
struct SurfaceMediaState: Equatable {
    var microphone = false
    var camera = false
    var playingAudio = false

    /// Any activity worth showing / storing.
    var isActive: Bool { microphone || camera || playingAudio }
    /// The subset that keeps the screen awake: an in-progress call. Audio playback deliberately
    /// does not — background audio shouldn't hold the display on.
    var isCapturing: Bool { microphone || camera }
}

final class SurfaceMediaStateStore: ObservableObject {
    static let shared = SurfaceMediaStateStore()
    private init() {}

    /// Active surfaces only, keyed by surface id. A surface with no entry is idle.
    @Published private(set) var states: [UUID: SurfaceMediaState] = [:]

    /// Record a surface's current media state. Stores it while active, removes it when idle, and
    /// re-derives the sleep assertion. A no-op when nothing changed, so redundant KVO fire-backs
    /// don't churn `@Published`.
    func set(_ state: SurfaceMediaState, surfaceID: UUID) {
        let stored: SurfaceMediaState? = state.isActive ? state : nil
        guard states[surfaceID] != stored else { return }
        if let stored { states[surfaceID] = stored } else { states.removeValue(forKey: surfaceID) }
        syncSleepAssertion()
    }

    /// Drop a surface's entry (its view is being torn down).
    func clear(surfaceID: UUID) {
        guard states.removeValue(forKey: surfaceID) != nil else { return }
        syncSleepAssertion()
    }

    /// The media state for a surface (a zeroed value when it has no entry / is nil).
    func state(for surfaceID: UUID?) -> SurfaceMediaState {
        guard let surfaceID else { return SurfaceMediaState() }
        return states[surfaceID] ?? SurfaceMediaState()
    }

    /// Whether any surface is capturing mic/camera — the input to the display-sleep assertion.
    var anyCapturing: Bool { states.values.contains(where: \.isCapturing) }

    /// Keep the one shared capture reason on `SleepInhibitor` in sync with the store. Deriving
    /// the assertion here (rather than pushing it from each observer) is what guarantees the
    /// tabs and the assertion always agree. Media playback contributes no reason.
    private func syncSleepAssertion() {
        SleepInhibitor.shared.set(anyCapturing, key: "capture")
    }
}
