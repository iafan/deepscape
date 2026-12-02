//
//  ExitTrace.swift
//  Deepscape
//

import Foundation
import MachO

/// Records the call stack of an unexpected `exit()` to `~/.deepscape/exit-trace.log`
/// (`exit-trace-debug.log` for a debug build).
///
/// Some framework failures end the process with `exit()` rather than a crash: an AttributeGraph
/// "precondition failure" inside a SwiftUI update quits with `exit(5)`. macOS writes no crash
/// report for that, and the unified log redacts the failure's text, so without this the only
/// evidence is that the app vanished. `exit()` runs `atexit` handlers on the thread that called
/// it, so the stack captured here is the one that decided to quit.
///
/// The entry is appended (earlier ones are kept) in the frame format of a macOS crash report:
/// frames in the stripped app binary read `??? (Deepscape + <offset>) [<address>]`, and a
/// `Binary Images` line carries the binary's load address and UUID, so
/// `node scripts/symbolicate.mjs ~/.deepscape/exit-trace.log` resolves them against the
/// release's stored dSYM.
enum ExitTrace {
    /// Set once AppKit commits to quitting, so a normal Quit (which also ends in `exit()`)
    /// records nothing.
    private static var isQuittingNormally = false

    /// Install the handler. Call once, early in launch.
    static func install() {
        atexit { ExitTrace.record() }
    }

    /// Call from `applicationWillTerminate`: the exit that follows is intentional.
    static func markQuittingNormally() {
        isQuittingNormally = true
    }

    private static func record() {
        guard !isQuittingNormally else { return }

        let addresses = Thread.callStackReturnAddresses.map { UInt(truncating: $0) }
        let app = mainImage()
        let thread = Thread.isMainThread ? "main thread" : "thread \(Thread.current.name ?? "unnamed")"

        // Each launch loads the binary at its own address; the `Process:` line starts a section
        // `symbolicate.mjs` resolves against that entry's own Binary Images line.
        var lines: [String] = ["Process: \(app?.name ?? "Deepscape") [\(getpid())]"]
        lines.append("Unexpected exit \(Date().formatted(.iso8601)) — build \(BuildInfo.build) (\(BuildInfo.commitSHA)), on \(thread)")
        for (index, address) in addresses.enumerated() {
            lines.append(String(format: "%-3d ", index) + describe(address, app: app))
        }
        if let app {
            lines.append("Binary Images:")
            lines.append(String(format: "0x%lx - ??? %@ <%@> %@", app.base, app.name, app.uuid, app.path))
        }
        lines.append("")

        sessionLog("ExitTrace: unexpected exit — call stack written to \(AppEnvironment.exitTraceFile.lastPathComponent)")
        sessionLogFlush()
        append(lines.joined(separator: "\n") + "\n")
    }

    /// One frame. Frames in the app binary use the crash-report form `symbolicate.mjs` rewrites,
    /// since the shipped binary is stripped and `dladdr` would name whatever exported symbol
    /// precedes the address. Other images keep the name `dladdr` finds there.
    private static func describe(_ address: UInt, app: Image?) -> String {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let fbase = info.dli_fbase else {
            return String(format: "??? [0x%lx]", address)
        }
        let base = UInt(bitPattern: fbase)
        let image = info.dli_fname.map { (String(cString: $0) as NSString).lastPathComponent } ?? "???"
        if let app, base == app.base {
            return String(format: "??? (%@ + %lu) [0x%lx]", app.name, address - base, address)
        }
        if let sname = info.dli_sname, let saddr = info.dli_saddr {
            return String(format: "%@ + %lu (%@) [0x%lx]",
                          String(cString: sname), address - UInt(bitPattern: saddr), image, address)
        }
        return String(format: "??? (%@ + %lu) [0x%lx]", image, address - base, address)
    }

    private struct Image {
        let base: UInt
        let name: String
        let path: String
        let uuid: String
    }

    /// The main executable (dyld image 0): its load address, file name, path and LC_UUID.
    private static func mainImage() -> Image? {
        guard let header = _dyld_get_image_header(0), let cPath = _dyld_get_image_name(0) else { return nil }
        let path = String(cString: cPath)
        var command = UnsafeRawPointer(header).advanced(by: MemoryLayout<mach_header_64>.size)
        for _ in 0..<header.pointee.ncmds {
            let load = command.assumingMemoryBound(to: load_command.self).pointee
            if load.cmd == LC_UUID {
                let uuid = command.assumingMemoryBound(to: uuid_command.self).pointee.uuid
                return Image(base: UInt(bitPattern: header), name: (path as NSString).lastPathComponent,
                             path: path, uuid: UUID(uuid: uuid).uuidString)
            }
            command = command.advanced(by: Int(load.cmdsize))
        }
        return nil
    }

    private static func append(_ text: String) {
        let url = AppEnvironment.exitTraceFile
        guard let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
