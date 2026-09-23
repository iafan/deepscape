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
    /// tab, `terminal` for a process running in a terminal pane, otherwise a generic
    /// helper / app glyph.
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
    /// Symmetric horizontal inset for the header, rows, and footer. Wide enough that the overlay
    /// scroller — which floats over the content's trailing edge rather than reserving a gutter —
    /// clears the right-most column instead of overlapping it.
    static let hPadding: CGFloat = 16
    /// Vertical breathing room applied symmetrically: top/bottom of the header, top/bottom of the
    /// footer, and above/below the rows.
    static let vPadding: CGFloat = 12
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
        // Header and footer are pinned to the top and bottom of the window via safe-area insets,
        // with only the rows inside the ScrollView. The ScrollView still spans the full window
        // height, so its scroller runs the whole height; the footer stays planted at the bottom
        // and the header at the top. Crucially there's no viewport-tracking `minHeight` fill on
        // the content, so nothing lags or oscillates during a resize — the scroller appears only
        // when the rows genuinely overflow, never as a transient flash. (A prior design crammed
        // header + fill + footer into one pinned-header LazyVStack; the fill fought the pinned
        // header into a bistable layout that flashed the scroller on resize.)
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
            .padding(.horizontal, Column.hPadding)
            .padding(.vertical, Column.vPadding)
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .background(bg)
        .frame(minWidth: 320, minHeight: 220)
    }

    private var header: some View {
        // Shares Column.spacing with ProcessRow, so the right-anchored columns line up with
        // the values beneath them rather than drifting left column by column.
        VStack(spacing: 0) {
            HStack(spacing: Column.spacing) {
                Text("Process").foregroundStyle(secondary)
                Spacer()
                Text("CPU").foregroundStyle(secondary).frame(width: Column.cpu, alignment: .trailing)
                Text("Memory").foregroundStyle(secondary).frame(width: Column.memory, alignment: .trailing)
                Text("PID").foregroundStyle(secondary).frame(width: Column.pid, alignment: .trailing)
            }
            .font(.caption.weight(.semibold))
            // Slightly tighter below the labels than above, so they sit a touch closer to the
            // divider than to the window's top edge.
            .padding(.top, Column.vPadding)
            .padding(.bottom, Column.vPadding - 4)
            Divider().overlay(secondary.opacity(0.3))
        }
        // Match the rows' horizontal inset so the right-anchored columns line up with the values
        // beneath them; the background still spans full width (padding is inside the frame).
        .padding(.horizontal, Column.hPadding)
        .background(bg)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider().overlay(secondary.opacity(0.3))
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
            .font(.system(size: 12).weight(.semibold).monospacedDigit())
            .padding(.vertical, Column.vPadding)
        }
        // Match the rows' horizontal inset so the totals line up under the columns above; the
        // background still spans full width (padding is inside the frame).
        .padding(.horizontal, Column.hPadding)
        .background(bg)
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
                // Keep both ends of a long pane name (window … program) visible.
                .truncationMode(.middle)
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
        ProcessSample(pid: 36120, name: "Deepscape / main → Group → Terminal (claude)", icon: "terminal",
                      cpu: 2.7, memBytes: 150 * 1024 * 1024),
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
        ProcessRow(sample: ProcessSample(pid: 36120, name: "Deepscape / main → Group → Terminal (claude)",
                                         icon: "terminal", cpu: 2.7,
                                         memBytes: 150 * 1024 * 1024),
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
