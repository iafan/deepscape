//
//  SleepInhibitor.swift
//  Deepscape
//
//  The single app-wide owner of a macOS power assertion that keeps the display awake —
//  and thus blocks the screensaver and the automatic lock — while any web surface has a
//  live reason to stay awake: a screen Wake Lock (`navigator.wakeLock`, which Google Meet
//  and other calls use) or actively-playing audible video.
//
//  WebKit's own `navigator.wakeLock` covers only a visible tab (it releases the lock as soon
//  as the tab is hidden), so it can't keep the screen awake for a call once you tab away.
//  Deepscape therefore owns this assertion itself, derived from `SurfaceMediaStateStore` (a
//  surface's live mic/camera — the whole call, visibility-independent) and driven by
//  `MediaWakeBridge` (playing unmuted video).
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

    /// Drop every reason an owner holds — called when a surface is torn down so a closed or
    /// crashed tab can't strand the assertion. `owner` is the key prefix before the `:`.
    func clearAll(owner: String) {
        let prefix = owner + ":"
        let before = reasons.count
        reasons = reasons.filter { !$0.hasPrefix(prefix) }
        if reasons.count != before { update() }
    }

    private func update() {
        let want = !reasons.isEmpty
        guard want != held else { return }
        if want {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Deepscape: video call or media playback" as CFString,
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
