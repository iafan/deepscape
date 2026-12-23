//
//  ProcessTree.swift
//  Deepscape
//
//  Facts about running processes, read from the kernel: who started whom, and what each one runs.
//

import Darwin
import Foundation

enum ProcessTree {
    /// Every live process's parent pid, from one `sysctl(KERN_PROC_ALL)` snapshot. Answers
    /// for any process, including root-owned ones like a pane's `login`.
    static func parents() -> [pid_t: pid_t] {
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

    static func executablePath(of pid: pid_t) -> String? {
        // PROC_PIDPATHINFO_MAXSIZE (4 * MAXPATHLEN) isn't surfaced to Swift; use its value.
        var buf = [CChar](repeating: 0, count: 4 * 1024)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
    }

    /// The process's arguments, its own name first; empty when the kernel won't say (another
    /// user's process).
    static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }
        // Layout: argc, the executable's path, NUL padding, then argc NUL-terminated arguments.
        let argc = Int(buf.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var rest = buf[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        var arguments: [String] = []
        while arguments.count < argc, !rest.isEmpty {
            let argument = rest.prefix { $0 != 0 }
            arguments.append(String(decoding: argument, as: UTF8.self))
            rest = rest.dropFirst(argument.count + 1)
        }
        return arguments
    }

    static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
