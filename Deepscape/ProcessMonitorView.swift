//
//  ProcessMonitorView.swift
//  Deepscape
//
//  The dumb, previewable rendering half of the process monitor: a `ProcessSample` row
//  model, a `ProcessMonitorViewModel` holding just the current snapshot, and the SwiftUI
//  list that draws them. Colors are injected (rather than read from `AppSettings`) and it
//  carries no dependency on the live sampler / `SurfaceRegistry` / proc APIs, so it builds
//  and previews in the DeepscapePreview target. The live sampler (`ProcessMonitorSampler`,
//  a `ProcessMonitorViewModel` subclass) and the tool window live in `ProcessMonitor.swift`.
//

import Combine
import Darwin
import SwiftUI

// MARK: - Row model

/// One process row. `id` is the pid, so SwiftUI keeps rows stable across refreshes and a
/// helper appearing/disappearing (a tab opening or closing) animates cleanly.
struct ProcessSample: Identifiable {
    let pid: pid_t
    let name: String
    /// SF Symbol for the row — `macwindow` for a WebContent process we matched to a live
    /// tab, otherwise a generic helper / app glyph.
    let icon: String
    /// CPU usage as a percentage of one core (so it can exceed 100% on multiple cores,
    /// matching Activity Monitor). nil until a second sample establishes a delta.
    let cpu: Double?
    let memBytes: UInt64
    var id: pid_t { pid }
}

// MARK: - View model

/// Holds the snapshot the view renders. The live sampler subclasses this and mutates
/// `main`/`children` on a timer; previews instantiate it directly with fixtures. Kept free
/// of the sampling machinery so it stays previewable.
@MainActor
class ProcessMonitorViewModel: ObservableObject {
    @Published var main: ProcessSample?
    @Published var children: [ProcessSample] = []

    var processCount: Int { children.count + (main == nil ? 0 : 1) }

    var totalCPU: Double {
        ([main].compactMap { $0 } + children).compactMap(\.cpu).reduce(0, +)
    }
    var totalMem: UInt64 {
        ([main].compactMap { $0 } + children).map(\.memBytes).reduce(0, +)
    }
}

// MARK: - Layout

/// Shared column geometry for the header, rows, and footer, so they stay aligned when a
/// width or the inter-column spacing is tweaked in one place.
private enum Column {
    static let spacing: CGFloat = 8
    static let icon: CGFloat = 18
    static let cpu: CGFloat = 64
    static let memory: CGFloat = 80
    static let pid: CGFloat = 56
    static let hPadding: CGFloat = 12
}

// MARK: - View

struct ProcessMonitorView: View {
    @ObservedObject var model: ProcessMonitorViewModel
    /// Injected theme colors (rather than read from `AppSettings`) so this view stays
    /// previewable.
    let bg: Color
    let fg: Color
    let accent: Color

    private var secondary: Color { fg.opacity(0.5) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(secondary.opacity(0.3))
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let main = model.main {
                        ProcessRow(sample: main, isMain: true, fg: fg, accent: accent)
                    }
                    ForEach(model.children) {
                        ProcessRow(sample: $0, isMain: false, fg: fg, accent: accent)
                    }
                    if model.main == nil && model.children.isEmpty {
                        Text("No processes")
                            .foregroundStyle(secondary)
                            .padding(.vertical, 20)
                    }
                }
            }
            Divider().overlay(secondary.opacity(0.3))
            footer
        }
        // One common horizontal inset for the whole client area, so the header/footer
        // dividers stop short of the window edges by the same amount as the content.
        .padding(.horizontal, Column.hPadding)
        .background(bg)
        .frame(minWidth: 320, minHeight: 220)
    }

    private var header: some View {
        // Shares Column.spacing with ProcessRow, so the right-anchored columns line up with
        // the values beneath them rather than drifting left column by column.
        HStack(spacing: Column.spacing) {
            Text("Process").foregroundStyle(secondary)
            Spacer()
            Text("CPU").foregroundStyle(secondary).frame(width: Column.cpu, alignment: .trailing)
            Text("Memory").foregroundStyle(secondary).frame(width: Column.memory, alignment: .trailing)
            Text("PID").foregroundStyle(secondary).frame(width: Column.pid, alignment: .trailing)
        }
        .font(.caption.weight(.semibold))
        .padding(.vertical, 8)
    }

    private var footer: some View {
        HStack(spacing: Column.spacing) {
            Text("\(model.processCount) processes")
                .foregroundStyle(secondary)
            Spacer()
            Text(ProcessRow.formatCPU(model.totalCPU))
                .foregroundStyle(fg).frame(width: Column.cpu, alignment: .trailing)
            Text(ProcessRow.formatMem(model.totalMem))
                .foregroundStyle(fg).frame(width: Column.memory, alignment: .trailing)
            // Empty PID column: a Text (not Color.clear) so it takes only its intrinsic
            // height and doesn't greedily stretch the footer vertically.
            Text("").frame(width: Column.pid)
        }
        .font(.caption.weight(.semibold).monospacedDigit())
        .padding(.vertical, 8)
    }
}

struct ProcessRow: View {
    let sample: ProcessSample
    let isMain: Bool
    let fg: Color
    let accent: Color

    private var secondary: Color { fg.opacity(0.5) }

    var body: some View {
        HStack(spacing: Column.spacing) {
            Image(systemName: sample.icon)
                .foregroundStyle(isMain ? accent : secondary)
                .frame(width: Column.icon)
            Text(sample.name)
                .foregroundStyle(fg)
                .fontWeight(isMain ? .semibold : .regular)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(Self.formatCPU(sample.cpu))
                .foregroundStyle(fg).frame(width: Column.cpu, alignment: .trailing)
            Text(Self.formatMem(sample.memBytes))
                .foregroundStyle(fg).frame(width: Column.memory, alignment: .trailing)
            // String(...) (not "\(...)") so the pid renders verbatim — a LocalizedStringKey
            // would add locale thousands separators (e.g. "36,095").
            Text(String(sample.pid))
                .foregroundStyle(secondary)
                .frame(width: Column.pid, alignment: .trailing)
                .textSelection(.enabled)
        }
        .font(.system(size: 12).monospacedDigit())
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    static func formatCPU(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f%%", value)
    }

    static func formatMem(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }
}

// MARK: - Previews

/// A representative snapshot shared by the canvas previews: the main process, two matched
/// browser tabs (one a shared WebContent process backing several tabs), and the generic
/// Networking / GPU helpers.
@MainActor private func previewModel() -> ProcessMonitorViewModel {
    let model = ProcessMonitorViewModel()
    model.main = ProcessSample(pid: 36095, name: "Deepscape", icon: "macwindow.on.rectangle",
                               cpu: 1.4, memBytes: 210 * 1024 * 1024)
    model.children = [
        ProcessSample(pid: 36098, name: "Claude", icon: "macwindow",
                      cpu: 0.3, memBytes: 180 * 1024 * 1024),
        ProcessSample(pid: 36099, name: "Deepscape Docs (+2)", icon: "macwindow",
                      cpu: 0.1, memBytes: 96 * 1024 * 1024),
        ProcessSample(pid: 36097, name: "WebKit · Networking", icon: "puzzlepiece.extension",
                      cpu: 0.0, memBytes: 22 * 1024 * 1024),
        ProcessSample(pid: 36096, name: "WebKit · GPU", icon: "puzzlepiece.extension",
                      cpu: nil, memBytes: 40 * 1024 * 1024),
    ]
    return model
}

#Preview("List — dark") {
    ProcessMonitorView(model: previewModel(), bg: Color(white: 0.12), fg: .white,
                       accent: Color(red: 0.3, green: 0.5, blue: 0.95))
        .frame(width: 420, height: 340)
        .environment(\.colorScheme, .dark)
}

#Preview("List — light") {
    ProcessMonitorView(model: previewModel(), bg: Color(white: 0.97), fg: .black,
                       accent: Color(red: 0.1, green: 0.35, blue: 0.9))
        .frame(width: 420, height: 340)
        .environment(\.colorScheme, .light)
}

#Preview("Row variants") {
    let accent = Color(red: 0.3, green: 0.5, blue: 0.95)
    return VStack(spacing: 0) {
        ProcessRow(sample: ProcessSample(pid: 36095, name: "Deepscape",
                                         icon: "macwindow.on.rectangle", cpu: 1.4,
                                         memBytes: 210 * 1024 * 1024),
                   isMain: true, fg: .white, accent: accent)
        ProcessRow(sample: ProcessSample(pid: 36098, name: "Claude", icon: "macwindow",
                                         cpu: 0.3, memBytes: 180 * 1024 * 1024),
                   isMain: false, fg: .white, accent: accent)
        ProcessRow(sample: ProcessSample(pid: 36096, name: "WebKit · GPU",
                                         icon: "puzzlepiece.extension", cpu: nil,
                                         memBytes: 40 * 1024 * 1024),
                   isMain: false, fg: .white, accent: accent)
    }
    // Match the inset ProcessMonitorView applies once at the container level, since these
    // standalone rows aren't hosted inside it.
    .padding(.horizontal, Column.hPadding)
    .frame(width: 420)
    .background(Color(white: 0.12))
    .environment(\.colorScheme, .dark)
}
