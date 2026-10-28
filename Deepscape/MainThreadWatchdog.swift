//
//  MainThreadWatchdog.swift
//  Deepscape
//

import Foundation

/// Records main-thread stalls in the session log. Every 10 s, off the main thread, it pings the
/// main queue; a ping still unanswered at the next check means the main thread has been blocked
/// for at least one interval. It logs once when a stall is noticed and once when it clears, so
/// a healthy session leaves no trace and a freeze is on record even if the app is later killed.
final class MainThreadWatchdog {
    static let shared = MainThreadWatchdog()

    private static let interval: DispatchTimeInterval = .seconds(10)

    private let queue = DispatchQueue(label: "com.deepscape.main-thread-watchdog")
    private var timer: DispatchSourceTimer?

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
            timer.setEventHandler { [weak self] in self?.checkMainThread() }
            timer.resume()
            self.timer = timer
        }
    }

    /// Only one ping is outstanding at a time.
    private func checkMainThread() {
        let now = Self.uptimeNs()
        if let sent = pingSentAt {
            if !reportedMainStall {
                reportedMainStall = true
                sessionLog("MainThreadWatchdog: main thread unresponsive for \(Self.seconds(now - sent))")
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
            sessionLog("MainThreadWatchdog: main thread responsive again after \(Self.seconds(Self.uptimeNs() - sent))")
        }
        pingSentAt = nil
        reportedMainStall = false
    }

    private static func seconds(_ ns: UInt64) -> String {
        String(format: "%.1f s", Double(ns) / 1_000_000_000)
    }

    /// Uptime that pauses during sleep (CLOCK_UPTIME_RAW), so a ping that spans a sleep isn't
    /// counted as a stall of that length.
    private static func uptimeNs() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }
}
