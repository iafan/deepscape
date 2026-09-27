//
//  TabSuspension.swift
//  Deepscape
//
//  Why a web-backed tab's web view (and web content process) was torn down and the tab left
//  on its open card. Carried on `Tab.suspension`; the open card shows `note` so a tab the app
//  suspended on its own explains itself instead of looking crashed. See
//  docs/internal/webview-memory-based-eviction.md.
//

import Foundation

enum TabSuspension: Equatable {
    /// The user chose Suspend Tab.
    case manual
    /// `MemoryGuard` freed it while macOS reported critical memory pressure.
    case memoryPressure(freedMB: Int)
    /// `MemoryGuard` freed it, while hidden, for exceeding the per-tab memory limit.
    case overLimit(footprintMB: Int, limitMB: Int)
    /// Its web content process died (usually a jetsam kill) while the tab was hidden.
    case processTerminated

    /// The second line of the open card; nil when the user suspended the tab themselves.
    var note: String? {
        switch self {
        case .manual:
            return nil
        case .memoryPressure(let freedMB):
            return "Suspended to free memory (\(Self.format(mb: freedMB))) when the system ran low"
        case .overLimit(let footprintMB, let limitMB):
            return "Suspended — the tab used \(Self.format(mb: footprintMB)) (limit \(Self.format(mb: limitMB)))"
        case .processTerminated:
            return "Unloaded by macOS to free memory"
        }
    }

    /// "820 MB" below a gigabyte, else "3.1 GB" (a whole number drops the decimal: "5 GB").
    static func format(mb: Int) -> String {
        guard mb >= 1024 else { return "\(mb) MB" }
        let gb = Double(mb) / 1024
        return gb.rounded() == gb ? "\(Int(gb)) GB" : String(format: "%.1f GB", gb)
    }
}
