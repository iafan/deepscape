//
//  SystemHealthMonitor.swift
//  Deepscape
//

import Foundation
import Darwin

/// Returns the process ultimately responsible for `pid`. WebKit's helper processes (WebContent,
/// GPU, Networking) are spawned by launchd — their parent pid is 1, not the app — so they're
/// attributed to their owning app through this "responsibility" SPI rather than the process tree.
@_silgen_name("responsibility_get_pid_responsible_for_pid")
private func responsibility_get_pid_responsible_for_pid(_ pid: pid_t) -> pid_t

/// Logs memory-pressure transitions and the churn of WebKit helper processes to the session
/// log, so a partial freeze — e.g. a jetsam storm killing the shared GPU process mid-call — leaves
/// a trace there instead of only in the system's ephemeral unified log. Critical pressure is also
/// handed to `MemoryGuard`, which suspends hidden tabs to relieve it.
///
/// Both are logged from the same memory-pressure events: the OS emits `.warning`/`.critical`
/// repeatedly while under pressure, which is exactly the window in which the GPU process gets
/// killed and relaunched, so sampling the GPU pid on each event reliably catches the change.
final class SystemHealthMonitor {
    static let shared = SystemHealthMonitor()

    private let queue = DispatchQueue(label: "com.deepscape.health")
    private var source: DispatchSourceMemoryPressure?
    /// Last observed pid of our shared WebKit GPU process; a change means it crashed and relaunched.
    private var lastGPUProcessPID: pid_t?
    /// Coalesce the OS's rapid-fire pressure events so a storm doesn't flood the log.
    private var lastLoggedLevel = ""
    private var lastLoggedUptime: TimeInterval = 0

    private init() {}

    /// Begin monitoring. Safe to call once, at launch.
    func start() {
        queue.async { [weak self] in
            guard let self, self.source == nil else { return }
            let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: self.queue)
            src.setEventHandler { [weak self] in self?.handlePressure() }
            src.resume()
            self.source = src
            // Seed the GPU baseline so the first real restart is logged, not the initial discovery.
            let helpers = Self.webKitHelperSummary()
            self.lastGPUProcessPID = helpers.gpuPID
            sessionLog("SystemHealthMonitor: started — app footprint \(Self.footprintMB()) MB, \(helpers.summary)")
        }
    }

    private func handlePressure() {
        guard let event = source?.data else { return }
        let level = event.contains(.critical) ? "CRITICAL" : "warning"
        // Ahead of the log throttle: every critical event may need tabs suspended.
        if event.contains(.critical) {
            DispatchQueue.main.async { MemoryGuard.shared.relievePressure() }
        }

        // Throttle: skip a repeat of the same level within 5s, but always log a level change.
        let now = ProcessInfo.processInfo.systemUptime
        guard level != lastLoggedLevel || now - lastLoggedUptime >= 5 else { return }
        lastLoggedLevel = level
        lastLoggedUptime = now

        let helpers = Self.webKitHelperSummary()
        sessionLog("SystemHealthMonitor: memory pressure \(level) — app footprint \(Self.footprintMB()) MB, \(helpers.summary)")

        if let gpu = helpers.gpuPID {
            if let last = lastGPUProcessPID, gpu != last {
                sessionLog("SystemHealthMonitor: GPU process pid changed \(last) → \(gpu) (crashed/relaunched)")
            }
            lastGPUProcessPID = gpu
        } else if let last = lastGPUProcessPID {
            sessionLog("SystemHealthMonitor: GPU process gone (pid \(last) no longer present)")
            lastGPUProcessPID = nil
        }
    }

    // MARK: - Metrics

    /// This process's physical memory footprint (`phys_footprint` from `TASK_VM_INFO`), in MB,
    /// or -1 if it can't be read.
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return -1 }
        return Int(info.phys_footprint) / (1024 * 1024)
    }

    /// Enumerates every process, keeps the WebKit helpers that this app is responsible for, and
    /// returns a one-line summary plus the current GPU-process pid (nil if none is running).
    static func webKitHelperSummary() -> (summary: String, gpuPID: pid_t?) {
        let selfPID = getpid()
        let sizeBytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard sizeBytes > 0 else { return ("WebKit helpers — enumeration unavailable", nil) }
        let capacity = Int(sizeBytes) / MemoryLayout<pid_t>.stride + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let filledBytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        guard filledBytes > 0 else { return ("WebKit helpers — enumeration unavailable", nil) }
        let n = min(Int(filledBytes) / MemoryLayout<pid_t>.stride, pids.count)

        var webContent = 0, networking = 0
        var gpuPID: pid_t?
        for i in 0..<n {
            let pid = pids[i]
            guard pid > 0 else { continue }
            // Cheap responsibility check first; only look up the path for our own processes.
            guard responsibility_get_pid_responsible_for_pid(pid) == selfPID else { continue }
            let path = executablePath(pid)
            if path.contains("WebKit.GPU") { gpuPID = pid }
            else if path.contains("WebKit.WebContent") { webContent += 1 }
            else if path.contains("WebKit.Networking") { networking += 1 }
        }
        let gpu = gpuPID.map { "GPU pid=\($0)" } ?? "GPU none"
        return ("WebKit helpers — web content: \(webContent), networking: \(networking), \(gpu)", gpuPID)
    }

    private static func executablePath(_ pid: pid_t) -> String {
        // proc_pidpath caps the path at PROC_PIDPATHINFO_MAXSIZE (4*MAXPATHLEN = 4096), which
        // isn't surfaced to Swift as a constant, so the size is spelled out here.
        var buf = [CChar](repeating: 0, count: 4096)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        return len > 0 ? String(cString: buf) : ""
    }
}
