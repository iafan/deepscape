//
//  ProcessMetrics.swift
//  Deepscape
//
//  Per-process measurements shared by the process monitor window (`ProcessMonitorSampler`)
//  and memory-based tab suspension (`MemoryGuard`): which web content process renders a web
//  view, and a process's resource usage.
//

import Darwin
import WebKit

enum ProcessMetrics {
    /// The pid of the web content process rendering `webView`, via WebKit's
    /// `-[WKWebView _webProcessIdentifier]` SPI. Called through a typed IMP guarded by
    /// `responds(to:)`, so a future OS dropping the selector yields nil rather than crashing.
    /// nil too while the web view has no process (not yet launched, or just terminated).
    static func webContentPID(of webView: WKWebView) -> pid_t? {
        typealias PIDFn = @convention(c) (AnyObject, Selector) -> pid_t
        let sel = NSSelectorFromString("_webProcessIdentifier")
        guard webView.responds(to: sel), let imp = webView.method(for: sel) else { return nil }
        let value = unsafeBitCast(imp, to: PIDFn.self)(webView, sel)
        return value > 0 ? value : nil
    }

    /// Resource usage of `pid` (CPU times, `ri_phys_footprint`, …), or nil if it can't be read
    /// (the process exited, or belongs to another user).
    static func rusage(_ pid: pid_t) -> rusage_info_v2? {
        var info = rusage_info_v2()
        let rc = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: (rusage_info_t?).self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return rc == 0 ? info : nil
    }

    /// `pid`'s physical memory footprint in MB — the figure Activity Monitor shows as "Memory".
    static func footprintMB(_ pid: pid_t) -> Int? {
        rusage(pid).map { Int($0.ri_phys_footprint / (1024 * 1024)) }
    }
}
