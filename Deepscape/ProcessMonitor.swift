//
//  ProcessMonitor.swift
//  Deepscape
//
//  The live half of the process monitor: the sampler that polls Deepscape's own process
//  group and the floating tool window that hosts it (Deepscape ▸ Show Processes). The dumb
//  rendering half — `ProcessSample`, `ProcessMonitorViewModel`, `ProcessMonitorView` — is
//  in `ProcessMonitorView.swift` so it stays previewable.
//
//  The app group is the main app process plus every process it is responsible for: the
//  WebKit WebContent / Networking / GPU XPC services, plugin apps, and everything started
//  in a terminal pane. The WebKit helpers are reparented to launchd, so they can't be
//  found by walking PPIDs. The link macOS keeps — and the one Activity Monitor groups by —
//  is the "responsible PID": every process this app spawns reports us as responsible for
//  it. We read that via
//  `responsibility_get_pid_responsible_for_pid` (resolved at runtime with dlsym, so a
//  missing symbol on some future OS degrades to just the main process rather than failing
//  to launch), and refresh on a timer while the window is open.
//
//  Rows are named after where the process lives in the layout: a WebContent process after
//  the tabs it renders, and a terminal pane's processes after the pane's path (window →
//  tab → …), found by walking the process tree up to the process Deepscape spawned for
//  the pane.
//

import AppKit
import Darwin
import SwiftUI

// MARK: - Responsible-PID lookup

/// `responsibility_get_pid_responsible_for_pid(pid)` — private but stable; the same call
/// Activity Monitor uses to attribute XPC helpers to the app that owns them. Resolved
/// lazily through `dlsym(RTLD_DEFAULT, …)`; nil if the symbol ever goes away.
private let responsiblePIDFn: (@convention(c) (pid_t) -> pid_t)? = {
    // RTLD_DEFAULT is (void *)-2 on Darwin.
    guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2),
                          "responsibility_get_pid_responsible_for_pid") else { return nil }
    return unsafeBitCast(sym, to: (@convention(c) (pid_t) -> pid_t).self)
}()

// MARK: - Sampler

/// Polls the process group on a timer while the window is open, publishing snapshots into
/// the `ProcessMonitorViewModel` the view observes. CPU% is derived from the change in
/// accumulated CPU time between successive samples.
@MainActor
final class ProcessMonitorSampler: ProcessMonitorViewModel {
    private var timer: Timer?
    /// Previous accumulated CPU time (mach ticks) per pid; the wall-clock time it was taken
    /// lets the next sample compute a rate.
    private var prevCPU: [pid_t: UInt64] = [:]
    private var prevSampleAt: Date?

    private static let appPID = getpid()
    /// Converts mach absolute-time units (the units of `ri_user_time`/`ri_system_time`) to
    /// nanoseconds: ns = ticks * numer / denom.
    private static let timebase: mach_timebase_info_data_t = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return tb
    }()

    func start() {
        refresh()
        // 2s cadence, like Activity Monitor's default. `.common` so it keeps firing while
        // the user drags/resizes the window.
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        prevCPU.removeAll()
        prevSampleAt = nil
    }

    // MARK: Sampling

    private func refresh() {
        let now = Date()
        let elapsed = prevSampleAt.map { now.timeIntervalSince($0) } ?? 0
        let pids = Self.groupPIDs()
        // Where every surface sits: its window title, then the tab titles down to it.
        let locations = Self.surfaceLocations()
        // WebContent PIDs mapped to the live tab titles they render (main thread only).
        let tabTitles = Self.webTabTitles(locations: locations)
        // Parent of every live process, and each terminal pane's root process -> its path.
        let parents = Self.parentPIDs()
        let paneNames = Self.terminalPaneNames(locations: locations, parents: parents)
        var nextCPU: [pid_t: UInt64] = [:]

        func sample(_ pid: pid_t, isMain: Bool) -> ProcessSample? {
            guard let usage = Self.rusage(pid) else { return nil }
            // ri_user_time/ri_system_time are in mach absolute-time units, not nanoseconds.
            let cpuTicks = usage.ri_user_time + usage.ri_system_time
            nextCPU[pid] = cpuTicks
            let cpu: Double?
            if elapsed > 0, let prior = prevCPU[pid], cpuTicks >= prior {
                let deltaNS = Double(cpuTicks - prior)
                    * Double(Self.timebase.numer) / Double(Self.timebase.denom)
                cpu = deltaNS / (elapsed * 1_000_000_000) * 100
            } else {
                cpu = nil
            }
            let name: String
            let icon: String
            if let titles = tabTitles[pid], !titles.isEmpty {
                // A WebContent process can back several tabs; name it after the first and
                // note how many more share it.
                name = titles.count == 1 ? titles[0] : "\(titles[0]) (+\(titles.count - 1))"
                icon = "macwindow"
            } else if !isMain,
                      let pane = Self.paneRoot(of: pid, parents: parents).flatMap({ paneNames[$0] }) {
                // Everything in a terminal pane — its login, shell, and whatever they start —
                // is named after the pane, with the program in brackets to tell them apart.
                // A descendant that detached from the terminal (e.g. an MCP server a CLI
                // started) still counts; one reparented to launchd has no path to the pane.
                name = "\(pane) (\(Self.displayName(pid)))"
                icon = "terminal"
            } else {
                name = Self.displayName(pid)
                icon = isMain ? "macwindow.on.rectangle" : "puzzlepiece.extension"
            }
            return ProcessSample(pid: pid, name: name, icon: icon, cpu: cpu,
                                 memBytes: usage.ri_phys_footprint)
        }

        main = sample(Self.appPID, isMain: true)
        children = pids
            .filter { $0 != Self.appPID }
            .compactMap { sample($0, isMain: false) }
            // Memory is steadier than CPU, so ordering by it avoids rows jumping around.
            .sorted { $0.memBytes > $1.memBytes }

        prevCPU = nextCPU
        prevSampleAt = now
    }

    /// The app's pid plus every process it is responsible for. Falls back to just the app
    /// if the responsibility symbol is unavailable.
    private static func groupPIDs() -> [pid_t] {
        guard let responsible = responsiblePIDFn else { return [appPID] }
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [appPID] }
        var buf = [pid_t](repeating: 0, count: Int(count) + 32)
        let bytes = proc_listallpids(&buf, Int32(buf.count * MemoryLayout<pid_t>.stride))
        guard bytes > 0 else { return [appPID] }
        let n = Int(bytes) / MemoryLayout<pid_t>.stride
        return buf.prefix(n).filter { $0 == appPID || responsible($0) == appPID }
    }

    /// Maps each live WebContent process to the labels of the surfaces it renders, using
    /// WebKit's `-[WKWebView _webProcessIdentifier]` SPI. Called via a typed IMP guarded by
    /// `responds(to:)`, so a future OS dropping the selector simply yields no matches (and
    /// the generic "WebKit · Web Content" name) rather than crashing. Main thread only.
    ///
    /// Browser surfaces are labeled by their live auto-title (the page title). Plugin/app
    /// surfaces don't have a meaningful page title, so they're labeled `{tab} (app: {type})`
    /// — e.g. `Tasks (app: notes)` — from the hosting tab's name and the surface's app type.
    private static func webTabTitles(locations: [UUID: [String]]) -> [pid_t: [String]] {
        typealias PIDFn = @convention(c) (AnyObject, Selector) -> pid_t
        let sel = NSSelectorFromString("_webProcessIdentifier")
        let registry = SurfaceRegistry.shared

        func pid(of coordinator: WebView.Coordinator) -> pid_t? {
            guard let webView = coordinator.wkWebView,
                  webView.responds(to: sel),
                  let imp = webView.method(for: sel) else { return nil }
            let value = unsafeBitCast(imp, to: PIDFn.self)(webView, sel)
            return value > 0 ? value : nil
        }

        var map: [pid_t: [String]] = [:]
        // Browser surfaces: the page title. Plugin coordinators are registered in
        // `coordinators` too (alongside `pluginCoordinators`), so skip those here and let the
        // plugin loop below label them — otherwise they'd be double-counted as their page title.
        for (surfaceID, coordinator) in registry.coordinators where registry.pluginCoordinators[surfaceID] == nil {
            guard let pid = pid(of: coordinator) else { continue }
            map[pid, default: []].append(coordinator.currentAutoTitle ?? "Web Content")
        }
        // Plugin/app surfaces: "{tab} (app: {type})".
        for (surfaceID, coordinator) in registry.pluginCoordinators {
            guard let pid = pid(of: coordinator) else { continue }
            // The last entry of a location is the tab that shows the surface.
            let tab = locations[surfaceID]?.last ?? coordinator.currentAutoTitle ?? "App"
            let label: String
            if case .plugin(let appType) = registry.cachedSurfaces[surfaceID]?.content {
                label = "\(tab) (app: \(appType))"
            } else {
                label = tab
            }
            map[pid, default: []].append(label)
        }
        return map
    }

    /// Every live surface's location, keyed by surface id: its window's title, then the
    /// display title of each tab on the way down to it (see `PaneNode.tabPaths`), e.g.
    /// `["Deepscape", "Group", "Terminal"]`. Labels mirror the Layout Tree window's window
    /// and tab rows. Built in one pass per refresh and shared by the web/plugin and terminal
    /// naming, so both agree on what a tab is called.
    private static func surfaceLocations() -> [UUID: [String]] {
        var map: [UUID: [String]] = [:]
        for controller in WindowController.allControllers {
            let window = controller.window?.title ?? "Window"
            for (surfaceID, tabs) in controller.rootPane.tabPaths {
                map[surfaceID] = [window] + tabs.map(\.displayTitle)
            }
        }
        return map
    }

    /// Each live terminal pane's path, keyed by the pane's root process — the one Deepscape
    /// started for it (its `login`), found by walking up from libghostty's foreground pid —
    /// e.g. `Deepscape → Group → Terminal`.
    private static func terminalPaneNames(locations: [UUID: [String]],
                                          parents: [pid_t: pid_t]) -> [pid_t: String] {
        var map: [pid_t: String] = [:]
        for (surfaceID, location) in locations {
            guard let container = SurfaceRegistry.shared.views[surfaceID] as? TerminalContainer,
                  let foreground = container.foregroundPID,
                  let root = paneRoot(of: foreground, parents: parents) else { continue }
            map[root] = location.joined(separator: " → ")
        }
        return map
    }

    /// The ancestor of `pid` (or `pid` itself) whose parent is the app — the process
    /// libghostty spawned for a pane. nil if `pid` doesn't descend from the app.
    private static func paneRoot(of pid: pid_t, parents: [pid_t: pid_t]) -> pid_t? {
        var current = pid
        while let parent = parents[current], parent > 1 {
            if parent == appPID { return current }
            current = parent
        }
        return nil
    }

    /// Every live process's parent pid, from one `sysctl(KERN_PROC_ALL)` snapshot. Answers
    /// for any process, including root-owned ones like a pane's `login`.
    private static func parentPIDs() -> [pid_t: pid_t] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [:] }
        // Headroom for processes started between the size query and the read.
        size += size / 8
        var procs = [kinfo_proc](repeating: kinfo_proc(),
                                 count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return [:] }
        let count = size / MemoryLayout<kinfo_proc>.stride
        var map: [pid_t: pid_t] = [:]
        map.reserveCapacity(count)
        for proc in procs.prefix(count) {
            map[proc.kp_proc.p_pid] = proc.kp_eproc.e_ppid
        }
        return map
    }

    private static func rusage(_ pid: pid_t) -> rusage_info_v2? {
        var info = rusage_info_v2()
        let rc = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: (rusage_info_t?).self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return rc == 0 ? info : nil
    }

    private static func displayName(_ pid: pid_t) -> String {
        // PROC_PIDPATHINFO_MAXSIZE (4 * MAXPATHLEN) isn't surfaced to Swift; use its value.
        var buf = [CChar](repeating: 0, count: 4 * 1024)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        let last = len > 0 ? (String(cString: buf) as NSString).lastPathComponent : ""
        switch last {
        case "com.apple.WebKit.WebContent": return "WebKit · Web Content"
        case "com.apple.WebKit.Networking": return "WebKit · Networking"
        case "com.apple.WebKit.GPU":        return "WebKit · GPU"
        default: return last.isEmpty ? "pid \(pid)" : last
        }
    }
}

// MARK: - Window

/// Owns the single Process Monitor tool window and its live sampler. `show()` creates the
/// window on first use and brings it forward thereafter; sampling runs only while it is open.
@MainActor
final class ProcessMonitorWindowController: NSObject, NSWindowDelegate {
    static let shared = ProcessMonitorWindowController()

    private var window: NSWindow?
    private var hostingView: NSHostingView<ProcessMonitorView>?
    private let model = ProcessMonitorSampler()

    func show() {
        if window == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
                styleMask: [.titled, .closable, .resizable, .utilityWindow],
                backing: .buffered,
                defer: false
            )
            panel.title = "Processes"
            panel.isReleasedWhenClosed = false
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.delegate = self
            let host = NSHostingView(rootView: makeView())
            panel.contentView = host
            hostingView = host
            panel.center()
            window = panel
            // Join spatial (leader-key) navigation like a regular window.
            LeaderKeyManager.shared.registerAuxiliaryWindow(panel)
        }
        // Force Deepscape's preferred light/dark style, like the Layout Tree / About windows,
        // and re-inject the current theme colors so a style change since last show applies.
        window?.appearance = AppSettings.shared.globalTheme.appearance
        hostingView?.rootView = makeView()
        model.start()
        window?.makeKeyAndOrderFront(nil)
    }

    /// The hosted view wired to the live model with the current global theme colors.
    private func makeView() -> ProcessMonitorView {
        let theme = AppSettings.shared.globalTheme
        return ProcessMonitorView(model: model, bg: theme.bg, fg: theme.fg,
                                  accent: theme.color("colors.selectionBg"))
    }

    // Stop sampling when the window closes; restarted on the next show().
    func windowWillClose(_ notification: Notification) {
        model.stop()
    }
}
