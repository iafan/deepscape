//
//  TabUsageTracker.swift
//  Deepscape
//
//  The rolling hour of attention behind the "Highlight recently used tabs" indicators. While the
//  setting is on, each full `span` the active tab of the focused window stays in front earns it
//  one token; the last `capacity` tokens (an hour's worth) are kept, the oldest evicted first,
//  so the whole budget is always allocated across the tabs used most recently. Tokens are kept
//  per tab only; a tab's total is summed over its `Tab.subtreeTabs` on read (`tokens(in:from:)`),
//  like the attention ring and media icons in `TabStripView`.
//
//  In memory only: history starts empty on each launch.
//

import AppKit
import Combine
import CoreGraphics

final class TabUsageTracker {
    static let shared = TabUsageTracker()
    private init() {}

    /// How often the active tab is checked. Finer than `span` so a switch away and back within
    /// a span still breaks it.
    static let sampleInterval: TimeInterval = 1
    /// Samples on one tab, after the one that first saw it, that earn it a token: 5 seconds. A
    /// shorter stay earns nothing, so clicking through tabs on the way to another leaves them
    /// unmarked.
    static let span = 5
    /// An hour of tokens (720), derived so it follows `span` and `sampleInterval`.
    static let capacity = Int(3600 / (Double(span) * sampleInterval))
    /// No input for this long and the user is away, so the sample breaks the run — a tab left
    /// in front over a break shouldn't take the whole budget.
    static let idleThreshold: TimeInterval = 120

    /// Tokens held per tab id, derived from `ring`. A tab with none has no entry; empty while
    /// the setting is off. Published so each `TabStripView` can refresh its own levels.
    @Published private(set) var counts: [UUID: Int] = [:]
    /// The recorded tokens, oldest overwritten first once full; `nextSlot` is the next write.
    private var ring: [UUID] = []
    private var nextSlot = 0
    private var timer: Timer?
    /// The tab the current unbroken run is on, and its samples since the run began (below `span`).
    private var runTabID: UUID?
    private var runLength = 0

    func start() { settingsDidChange() }

    /// Start or stop sampling to follow the setting. Turning it off drops the history, so it
    /// starts afresh when it's next turned on.
    func settingsDidChange() {
        if AppSettings.shared.highlightRecentlyUsedTabs.boolValue {
            guard timer == nil else { return }
            timer = Timer.scheduledTimer(withTimeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
                self?.sample()
            }
        } else {
            timer?.invalidate()
            timer = nil
            ring = []
            nextSlot = 0
            runTabID = nil
            runLength = 0
            if !counts.isEmpty { counts = [:] }
        }
    }

    /// A tab's tokens plus those of every tab nested inside it, from a snapshot of `counts`.
    /// Takes the snapshot as an argument because `$counts` delivers the new value before the
    /// property is assigned, so a subscriber reading `counts` would see the old one.
    static func tokens(in tab: Tab, from counts: [UUID: Int]) -> Int {
        tab.subtreeTabs.reduce(0) { $0 + counts[$1.id, default: 0] }
    }

    /// Extend the run on the tab in front, crediting it a token each time the run reaches
    /// `span`. Anything else — another tab, no focused window, the user away — breaks the run.
    private func sample() {
        guard let tabID = activeTabID() else {
            runTabID = nil
            runLength = 0
            return
        }
        // The tab may have come to the front just before this sample, so the run's time starts
        // here: `span` more samples then guarantee a full span on it.
        guard tabID == runTabID else {
            runTabID = tabID
            runLength = 0
            return
        }
        runLength += 1
        if runLength == Self.span {
            record(tabID)
            runLength = 0
        }
    }

    /// The active tab of the focused window while the user is at the computer, else `nil`.
    private func activeTabID() -> UUID? {
        guard NSApp.isActive,
              let controller = WindowController.allControllers.first(where: { $0.isWindowFocused })
        else { return nil }
        // `~0` is `kCGAnyInputEventType`: the time since any keyboard or mouse input.
        let idle = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard idle < Self.idleThreshold else { return nil }
        return controller.selectedTabID
    }

    private func record(_ tabID: UUID) {
        if ring.count < Self.capacity {
            ring.append(tabID)
            counts[tabID, default: 0] += 1
            return
        }
        let evicted = ring[nextSlot]
        ring[nextSlot] = tabID
        nextSlot = (nextSlot + 1) % Self.capacity
        guard evicted != tabID else { return }
        if let left = counts[evicted], left > 1 {
            counts[evicted] = left - 1
        } else {
            counts.removeValue(forKey: evicted)
        }
        counts[tabID, default: 0] += 1
    }
}
