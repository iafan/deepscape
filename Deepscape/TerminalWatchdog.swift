//
//  TerminalWatchdog.swift
//  Deepscape
//

import Foundation
import GhosttyKit

/// EXPERIMENTAL instrumentation for the libghostty renderer hang
/// (docs/internal/libghostty-deadlock-issue.md): a terminal's renderer wedges inside
/// `CVDisplayLinkStop`, the pane stops drawing, and once its mailbox fills the next main-thread
/// push to it (a resize, a focus change) freezes the app.
///
/// Every 10 s, off the main thread, it checks that the main thread still answers and reads each
/// live terminal's renderer health through libghostty's experimental
/// `ghostty_deepscape_renderer_health`, which never blocks. It writes to the session log only
/// when something is wrong — once when a problem appears and once when it clears — so a healthy
/// session leaves no trace, and a wedge is on record before any freeze it later causes.
final class TerminalWatchdog {
    static let shared = TerminalWatchdog()

    private static let interval: DispatchTimeInterval = .seconds(10)
    /// A display-link call running this long is stuck; a healthy one returns in microseconds.
    private static let stuckCallNs: UInt64 = 2_000_000_000
    /// A completed display-link call slower than this is logged as a near-miss.
    private static let slowCallNs: UInt64 = 250_000_000
    /// Queued messages left undrained this long (on two consecutive checks) mean the renderer
    /// is stalled somewhere other than a display-link call.
    private static let stalledDrainNs: UInt64 = 5_000_000_000

    /// What's been logged about one surface, so each problem is reported once.
    private struct SurfaceState {
        let label: String
        var stuckSince: UInt64?
        var reportedFullMailbox = false
        var stalledChecks = 0
        var slowestLogged: UInt64 = 0
    }

    private let queue = DispatchQueue(label: "com.deepscape.terminal-watchdog")
    private var timer: DispatchSourceTimer?

    /// Guards `surfaces`. A check holds it while it reads health, so `unregister` — called just
    /// before `ghostty_surface_free` — can't free a surface mid-read.
    private let lock = NSLock()
    private var surfaces: [UnsafeMutableRawPointer: SurfaceState] = [:]

    /// Uptime of the main-thread ping still awaiting an answer; nil once answered.
    private var pingSentAt: UInt64?
    private var reportedMainStall = false

    private init() {}

    /// Begin checking. Safe to call once, at launch.
    func start() {
        queue.async { [weak self] in
            guard let self, self.timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + Self.interval, repeating: Self.interval, leeway: .seconds(1))
            timer.setEventHandler { [weak self] in self?.check() }
            timer.resume()
            self.timer = timer
        }
    }

    /// Watch a live surface. `label` names it in the log (its tab's short id).
    func register(_ surface: ghostty_surface_t, label: String) {
        lock.withLock { surfaces[surface] = SurfaceState(label: label) }
    }

    /// Stop watching a surface. Must be called before the surface is freed.
    func unregister(_ surface: ghostty_surface_t) {
        lock.withLock { surfaces[surface] = nil }
    }

    // MARK: - Checks

    private func check() {
        checkMainThread()
        lock.withLock {
            for surface in Array(surfaces.keys) {
                checkRenderer(surface, &surfaces[surface]!)
            }
        }
    }

    /// An unanswered ping from the previous check means the main thread has been blocked for at
    /// least one interval. Only one ping is outstanding at a time.
    private func checkMainThread() {
        let now = Self.uptimeNs()
        if let sent = pingSentAt {
            if !reportedMainStall {
                reportedMainStall = true
                sessionLog("TerminalWatchdog: main thread unresponsive for \(Self.seconds(now - sent))")
            }
            return
        }
        pingSentAt = now
        DispatchQueue.main.async { [weak self] in
            self?.queue.async { self?.mainAnswered() }
        }
    }

    private func mainAnswered() {
        if reportedMainStall, let sent = pingSentAt {
            sessionLog("TerminalWatchdog: main thread responsive again after \(Self.seconds(Self.uptimeNs() - sent))")
        }
        pingSentAt = nil
        reportedMainStall = false
    }

    private func checkRenderer(_ surface: ghostty_surface_t, _ state: inout SurfaceState) {
        let h = ghostty_deepscape_renderer_health(surface)
        let mailbox = "mailbox \(h.mailbox_len)/\(h.mailbox_capacity)"

        if h.display_link_slowest_ns > max(state.slowestLogged, Self.slowCallNs) {
            state.slowestLogged = h.display_link_slowest_ns
            sessionLog("TerminalWatchdog: terminal \(state.label) — slowest display-link call so far took \(Self.seconds(h.display_link_slowest_ns))")
        }

        let stuckCall = h.display_link_call != GHOSTTY_DEEPSCAPE_DISPLAY_LINK_NONE.rawValue
            && h.display_link_call_ns > Self.stuckCallNs
        let undrained = h.mailbox_len > 0 && h.since_mailbox_drain_ns > Self.stalledDrainNs
        state.stalledChecks = undrained ? state.stalledChecks + 1 : 0
        let stalled = stuckCall || state.stalledChecks >= 2

        if stalled, state.stuckSince == nil {
            state.stuckSince = Self.uptimeNs()
            let reason = stuckCall
                ? "stuck in \(Self.callName(h)) for \(Self.seconds(h.display_link_call_ns))"
                : "not draining its mailbox (last drain \(Self.seconds(h.since_mailbox_drain_ns)) ago)"
            sessionLog("TerminalWatchdog: terminal \(state.label) renderer \(reason), \(mailbox)")
        }
        if stalled, !state.reportedFullMailbox, h.mailbox_len >= h.mailbox_capacity {
            state.reportedFullMailbox = true
            sessionLog("TerminalWatchdog: terminal \(state.label) \(mailbox) full — the next main-thread push to it (resize, focus, display change) blocks")
        }
        if !stalled, let since = state.stuckSince {
            sessionLog("TerminalWatchdog: terminal \(state.label) renderer recovered after \(Self.seconds(Self.uptimeNs() - since)), \(mailbox)")
            state.stuckSince = nil
            state.reportedFullMailbox = false
        }
    }

    // MARK: - Formatting

    private static func callName(_ h: ghostty_deepscape_renderer_health_s) -> String {
        switch h.display_link_call {
        case GHOSTTY_DEEPSCAPE_DISPLAY_LINK_STOP.rawValue: return "CVDisplayLinkStop"
        case GHOSTTY_DEEPSCAPE_DISPLAY_LINK_START.rawValue: return "CVDisplayLinkStart"
        case GHOSTTY_DEEPSCAPE_DISPLAY_LINK_SET_DISPLAY.rawValue:
            return "CVDisplayLinkSetCurrentCGDisplay(\(h.display_link_display_id))"
        default: return "display-link call \(h.display_link_call)"
        }
    }

    private static func seconds(_ ns: UInt64) -> String {
        String(format: "%.1f s", Double(ns) / 1_000_000_000)
    }

    /// The clock libghostty's health counters use (CLOCK_UPTIME_RAW), so a stall that spans a
    /// sleep isn't overstated.
    private static func uptimeNs() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }
}
