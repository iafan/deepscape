//
//  SleepInhibitor.swift
//  Deepscape
//
//  The single app-wide owner of a macOS power assertion that keeps the display awake —
//  and thus blocks the screensaver and the automatic lock — while any web surface is on a
//  call (live mic/camera, derived from `SurfaceMediaStateStore`).
//
//  WebKit keeps the display awake for ordinary audible video by itself (its
//  "HTMLMediaElement playback" assertion), but not for a WebRTC call: Google Meet's streams
//  get no WebKit assertion, and `navigator.wakeLock` is released as soon as the tab is hidden.
//  Without this assertion the screen locks a few minutes into a call.
//
//  Reasons are reference-counted across every tab in every window (an opaque string key per
//  owner+kind). The one assertion is created when the first reason appears and released when
//  the last one clears — held regardless of whether Deepscape is frontmost, so tabbing away
//  from a call still keeps the screen alive.
//

import Foundation
import IOKit.pwr_mgt

final class SleepInhibitor {
    static let shared = SleepInhibitor()
    private init() {}

    /// Active reasons, each an opaque `"<owner>:<kind>"` key. The assertion is held iff this
    /// is non-empty. A set (not a count) so a repeated "on" for the same reason is idempotent
    /// and can't leak the assertion.
    private var reasons: Set<String> = []

    /// The live assertion id while `held`; undefined otherwise.
    private var assertionID: IOPMAssertionID = IOPMAssertionID(0)
    private var held = false

    /// Turn a single reason on or off. Idempotent per key. Must be called on the main thread
    /// (WKScriptMessageHandler delivers there).
    func set(_ on: Bool, key: String) {
        let changed = on ? reasons.insert(key).inserted : (reasons.remove(key) != nil)
        guard changed else { return }
        update()
    }

    private func update() {
        let want = !reasons.isEmpty
        guard want != held else { return }
        if want {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Deepscape: video call" as CFString,
                &id
            )
            if result == kIOReturnSuccess {
                assertionID = id
                held = true
                sessionLog("SleepInhibitor: display-sleep assertion HELD (\(reasons.count) reason(s))")
            } else {
                sessionLog("SleepInhibitor: IOPMAssertionCreateWithName failed (\(result))")
            }
        } else {
            IOPMAssertionRelease(assertionID)
            assertionID = IOPMAssertionID(0)
            held = false
            sessionLog("SleepInhibitor: display-sleep assertion RELEASED")
        }
    }
}
