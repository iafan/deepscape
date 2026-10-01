//
//  GhosttyClipboard.swift
//  Deepscape
//
//  Completing a libghostty clipboard request from Swift values. Shared by the read callback
//  in `TerminalApp` and `TerminalClipboardConfirmation`, so both hand libghostty the same
//  C payload.
//

import Foundation
import GhosttyKit

enum GhosttyClipboard {
    /// Complete the request `state` names with `contents` (and, for a listing request, the
    /// `available` MIME types). `confirmed: false` lets libghostty apply `clipboard-read` and
    /// `clipboard-paste-protection`, diverting to `confirm_read_clipboard_cb` when they call
    /// for a prompt; `true` is the user's answer to that prompt.
    static func complete(surface: ghostty_surface_t, state: UnsafeMutableRawPointer,
                         contents: [(mime: String, data: Data)], available: [String] = [],
                         confirmed: Bool) {
        // C copies of every string and buffer, freed once libghostty has consumed them —
        // `ghostty_surface_complete_clipboard_request` only borrows them for the call.
        var allocations: [UnsafeMutableRawPointer] = []
        defer { allocations.forEach { free($0) } }
        func cCopy(_ bytes: Data) -> UnsafePointer<CChar> {
            let p = malloc(max(bytes.count, 1))!
            bytes.copyBytes(to: p.assumingMemoryBound(to: UInt8.self), count: bytes.count)
            allocations.append(p)
            return UnsafePointer(p.assumingMemoryBound(to: CChar.self))
        }
        func cString(_ s: String) -> UnsafePointer<CChar> { cCopy(Data(s.utf8) + [0]) }

        let cContents = contents.map {
            ghostty_clipboard_content_s(
                mime: cString($0.mime), data: cCopy($0.data), len: $0.data.count)
        }
        let cAvailable: [UnsafePointer<CChar>?] = available.map { cString($0) }
        cContents.withUnsafeBufferPointer { contentsPtr in
            cAvailable.withUnsafeBufferPointer { availablePtr in
                var complete = ghostty_clipboard_complete_s(
                    contents: contentsPtr.baseAddress,
                    contents_len: contentsPtr.count,
                    available: availablePtr.baseAddress,
                    available_len: availablePtr.count,
                    confirmed: confirmed,
                    remember: false)
                ghostty_surface_complete_clipboard_request(surface, &complete, state)
            }
        }
    }
}
