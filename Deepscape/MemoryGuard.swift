//
//  MemoryGuard.swift
//  Deepscape
//
//  Suspends web-backed tabs (browser and app) on its own to keep Deepscape from driving the
//  system into jetsam — which kills the shared WebKit GPU process and freezes every web view
//  at once. Three triggers, all ending in the same `TabViewStore.suspendView` the Suspend Tab
//  menu item uses, with the reason recorded on `Tab.suspension` for the open card:
//
//    - critical memory pressure (`SystemHealthMonitor`): suspend the largest hidden tabs, one
//      at a time, until the pressure eases;
//    - the per-tab memory limit (Settings): a hidden tab over it is suspended; a visible one
//      gets an urgent notification with Recycle / Suspend actions instead;
//    - a hidden tab's web content process dying: park it on its card rather than reloading it
//      into a system that is short of memory.
//
//  A tab is only ever suspended automatically while it is off screen, past a grace window,
//  not using the microphone, camera, or audio, and not being worked in by a program.
//

import AppKit
import WebKit

final class MemoryGuard {
    static let shared = MemoryGuard()
    private init() {}

    /// How often tab visibility and footprints are sampled. Short enough that the grace window
    /// below is measured from roughly when a tab left the screen; the per-tab sampling is a
    /// couple of syscalls, so it stays cheap.
    private static let pollInterval: TimeInterval = 10
    /// How long a tab must have been off screen before it may be suspended, so switching away
    /// from a tab (or glancing between two) doesn't cost it its page.
    private static let visibleGrace: TimeInterval = 60
    /// Pause between suspensions while relieving pressure, letting the kernel account for the
    /// freed process before the level is re-read.
    private static let pressureStepDelay: TimeInterval = 3
    /// Tabs smaller than this aren't worth a reload to relieve pressure.
    private static let pressureMinimumMB = 150

    private var timer: Timer?
    /// When each surface was last seen on screen. A surface with no entry hasn't been seen since
    /// launch (a restored background tab), so it is past the grace window.
    private var lastOnScreen: [UUID: Date] = [:]
    /// Visible tabs already warned about exceeding the limit, so the warning fires once per
    /// crossing. A tab re-arms by dropping back under the limit or going away (suspended/closed).
    private var warnedOverLimit: Set<UUID> = []
    /// Set while a pressure drain is stepping, so repeated `.critical` events don't start
    /// parallel drains.
    private var relievingPressure = false
    /// Tabs that refused suspension during the current drain, so it doesn't retry them forever.
    private var drainSkipped: Set<UUID> = []

    /// Begin sampling. Call once at launch, on the main thread.
    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    // MARK: - Web tabs

    /// One live web-backed tab, as sampled.
    private struct WebTab {
        let surfaceID: UUID
        let title: String
        let host: WindowController
        let footprintMB: Int
        let onScreen: Bool
    }

    /// Every live web-backed tab across all windows, with its web content process footprint.
    /// Records which are on screen (`lastOnScreen`) as a side effect. Leaves out a tab whose
    /// process renders another tab too (a `window.open` pair): its footprint can't be
    /// attributed, and suspending one half frees nothing.
    private func sampleWebTabs(now: Date) -> [WebTab] {
        let registry = SurfaceRegistry.shared
        var found: [(tab: Tab, host: WindowController, pid: pid_t, onScreen: Bool)] = []
        var tabsPerPID: [pid_t: Int] = [:]
        for controller in WindowController.allControllers {
            let onScreenIDs = Self.windowIsOnScreen(controller) ? Set(controller.visibleSurfaceIDs) : []
            for tab in controller.allTabs {
                guard let surface = tab.surface, surface.app.isWebBacked,
                      case .open = registry.lifecycle(for: surface.id),
                      let webView = registry.coordinator(for: surface.id)?.wkWebView,
                      let pid = ProcessMetrics.webContentPID(of: webView) else { continue }
                let onScreen = onScreenIDs.contains(surface.id)
                if onScreen { lastOnScreen[surface.id] = now }
                found.append((tab, controller, pid, onScreen))
                tabsPerPID[pid, default: 0] += 1
            }
        }
        let live = Set(found.compactMap { $0.tab.surfaceID })
        lastOnScreen = lastOnScreen.filter { live.contains($0.key) }
        warnedOverLimit.formIntersection(live)

        return found.compactMap { entry in
            guard tabsPerPID[entry.pid] == 1, let surfaceID = entry.tab.surfaceID,
                  let footprint = ProcessMetrics.footprintMB(entry.pid) else { return nil }
            return WebTab(surfaceID: surfaceID, title: entry.tab.displayTitle, host: entry.host,
                          footprintMB: footprint, onScreen: entry.onScreen)
        }
    }

    /// Whether `tab` may be suspended without the user asking: off screen past the grace
    /// window, not using the microphone, camera, or audio, and with no program's command at work.
    private func isEligible(_ tab: WebTab, now: Date) -> Bool {
        guard !tab.onScreen else { return false }
        if let seen = lastOnScreen[tab.surfaceID], now.timeIntervalSince(seen) < Self.visibleGrace { return false }
        return !SurfaceMediaStateStore.shared.state(for: tab.surfaceID).isActive
            && !SurfaceControlStore.shared.isBusy(tab.surfaceID)
    }

    /// A window's content is on screen: shown, not minimized, and not fully covered (or hidden
    /// with the app).
    private static func windowIsOnScreen(_ controller: WindowController) -> Bool {
        guard let window = controller.window else { return false }
        return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }

    @discardableResult
    private func suspend(_ tab: WebTab, reason: TabSuspension) -> Bool {
        let suspended = tab.host.suspendSurfaceTab(tab.surfaceID, reason: reason)
        sessionLog("MemoryGuard: \(suspended ? "suspended" : "could not suspend") [\(tab.title)] (\(tab.footprintMB) MB) — \(reason)")
        return suspended
    }

    // MARK: - Per-tab memory limit

    /// The per-tab limit in MB, or nil when it's turned off.
    private static var tabLimitMB: Int? {
        let settings = AppSettings.shared
        guard settings.tabMemoryLimitEnabled.boolValue else { return nil }
        return max(1, settings.tabMemoryLimitGB.intValue) * 1024
    }

    private func poll() {
        let now = Date()
        let tabs = sampleWebTabs(now: now)
        guard let limitMB = Self.tabLimitMB else { return }
        for tab in tabs {
            guard tab.footprintMB > limitMB else {
                warnedOverLimit.remove(tab.surfaceID)
                continue
            }
            if isEligible(tab, now: now) {
                suspend(tab, reason: .overLimit(footprintMB: tab.footprintMB, limitMB: limitMB))
            } else if tab.onScreen, !warnedOverLimit.contains(tab.surfaceID) {
                warnedOverLimit.insert(tab.surfaceID)
                warnOverLimit(tab, limitMB: limitMB)
            }
            // Hidden but inside the grace window or playing media: a later poll decides.
        }
    }

    /// Tell the user a tab they're looking at is over the limit. Urgent, so it shows even
    /// though it comes from the active tab; the tag keeps a repeat from stacking banners.
    private func warnOverLimit(_ tab: WebTab, limitMB: Int) {
        sessionLog("MemoryGuard: [\(tab.title)] is over the limit on screen (\(tab.footprintMB) MB > \(limitMB) MB) — warning")
        SurfaceRegistry.shared.deliverNotification(
            surfaceID: tab.surfaceID,
            title: "Tab is using \(TabSuspension.format(mb: tab.footprintMB))",
            body: "\(tab.title) is over the \(TabSuspension.format(mb: limitMB)) memory limit. Recycle it to free the memory, or suspend it.",
            transient: true,
            options: TabNotificationOptions(urgent: true,
                                            category: SystemNotificationForwarder.memoryLimitCategoryID,
                                            tag: "memory-limit")
        )
    }

    /// The warning banner's Recycle action: rebuild the tab in place, freeing its old process.
    func recycle(surfaceID: UUID) {
        guard let host = SurfaceRegistry.shared.hostController(forSurface: surfaceID) else { return }
        sessionLog("MemoryGuard: recycling \(surfaceID.uuidString.prefix(4)) from the limit warning")
        host.recycleSurfaceTab(surfaceID)
        warnedOverLimit.remove(surfaceID)
    }

    /// The warning banner's Suspend action. Recorded as over the limit (the card says so) when
    /// the footprint is still readable, else as a plain manual suspend.
    func suspend(surfaceID: UUID) {
        let now = Date()
        if let tab = sampleWebTabs(now: now).first(where: { $0.surfaceID == surfaceID }),
           let limitMB = Self.tabLimitMB, tab.footprintMB > limitMB {
            suspend(tab, reason: .overLimit(footprintMB: tab.footprintMB, limitMB: limitMB))
        } else {
            SurfaceRegistry.shared.hostController(forSurface: surfaceID)?
                .suspendSurfaceTab(surfaceID, reason: .manual)
        }
    }

    // MARK: - Critical memory pressure

    /// macOS reported critical memory pressure. Suspends the largest eligible tab, then keeps
    /// going — one tab per `pressureStepDelay` — while the pressure stays critical.
    func relievePressure() {
        guard AppSettings.shared.suspendUnderPressure.boolValue, !relievingPressure else { return }
        relievingPressure = true
        drainSkipped = []
        relievePressureStep(knownCritical: true)
    }

    private func relievePressureStep(knownCritical: Bool) {
        // The dispatch source reports transitions only, so the level after a suspension is
        // read directly. Unreadable: stop after the step the event itself justified.
        if !knownCritical {
            guard Self.systemPressureIsCritical() == true else {
                sessionLog("MemoryGuard: memory pressure eased — app footprint \(SystemHealthMonitor.footprintMB()) MB")
                relievingPressure = false
                return
            }
        }
        let now = Date()
        let candidate = sampleWebTabs(now: now)
            .filter { isEligible($0, now: now) && $0.footprintMB >= Self.pressureMinimumMB
                && !drainSkipped.contains($0.surfaceID) }
            .max { $0.footprintMB < $1.footprintMB }
        guard let candidate else {
            sessionLog("MemoryGuard: critical memory pressure — no eligible tab left to suspend")
            relievingPressure = false
            return
        }
        if !suspend(candidate, reason: .memoryPressure(freedMB: candidate.footprintMB)) {
            drainSkipped.insert(candidate.surfaceID)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pressureStepDelay) { [weak self] in
            self?.relievePressureStep(knownCritical: false)
        }
    }

    /// Whether the system's memory pressure is currently critical, read from the kernel
    /// (`kern.memorystatus_vm_pressure_level`: 1 normal, 2 warning, 4 critical). nil if
    /// unreadable.
    private static func systemPressureIsCritical() -> Bool? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return nil }
        return level >= 4
    }

    // MARK: - Web content process termination

    /// A web-backed tab's web content process died. Returns true when the tab is off screen:
    /// it is suspended (after WebKit finishes delivering the callback) instead of reloaded, so
    /// a jetsam kill doesn't immediately re-inflate memory. False — reload in place — for a
    /// tab on screen or one no window hosts.
    func webContentProcessTerminated(surfaceID: UUID) -> Bool {
        // A surface already torn down (suspended, or closed and awaiting its reap) has nothing
        // to recover; reloading its dead web view would only start a process nobody shows.
        if SurfaceRegistry.shared.isTornDown(surfaceID) { return true }
        guard let host = SurfaceRegistry.shared.hostController(forSurface: surfaceID) else { return false }
        if Self.windowIsOnScreen(host), host.visibleSurfaceIDs.contains(surfaceID) { return false }
        DispatchQueue.main.async {
            if host.suspendSurfaceTab(surfaceID, reason: .processTerminated) {
                sessionLog("MemoryGuard: suspended \(surfaceID.uuidString.prefix(4)) — its web content process terminated while hidden")
            } else {
                // Refused (its media state still reads as capturing): recover it the usual way.
                SurfaceRegistry.shared.coordinator(for: surfaceID)?.wkWebView?.reload()
            }
        }
        return true
    }
}
