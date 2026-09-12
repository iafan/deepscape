//
//  ProcessMonitorPreview.swift
//  DeepscapePreview
//
//  A standalone harness for the dumb `ProcessMonitorView`. It feeds a `ProcessMonitorViewModel`
//  with a fixed set of fixture rows — the main app process, a couple of matched browser tabs
//  (macwindow icon), and the generic WebKit helpers — so the list's layout, theming, totals
//  footer, and icon choices can be checked in light and dark without the live sampler, a web
//  view, or the running app.
//

import SwiftUI

struct ProcessMonitorPreview: View {
    @State private var scheme: ColorScheme = .dark
    @StateObject private var model = ProcessMonitorPreview.fixtureModel()

    private var fg: Color { scheme == .dark ? .white : .black }
    private var bg: Color { scheme == .dark ? Color(white: 0.12) : Color(white: 0.97) }
    private var accent: Color { scheme == .dark ? Color(red: 0.3, green: 0.5, blue: 0.95)
                                                 : Color(red: 0.1, green: 0.35, blue: 0.9) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("ProcessMonitorView — process group with CPU / memory")
                .font(.headline)

            Picker("Scheme", selection: $scheme) {
                Text("Dark").tag(ColorScheme.dark)
                Text("Light").tag(ColorScheme.light)
            }
            .pickerStyle(.segmented)
            .frame(width: 200)

            ProcessMonitorView(model: model, bg: bg, fg: fg, accent: accent)
                .frame(width: 420, height: 340)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(fg.opacity(0.15)))

            Spacer()
        }
        .padding(16)
        .frame(width: 560, height: 520, alignment: .topLeading)
        .background(bg)
        .environment(\.colorScheme, scheme)
    }

    /// A representative snapshot: the main process, two browser tabs (one a shared WebContent
    /// process backing several tabs), and the generic Networking / GPU helpers.
    @MainActor private static func fixtureModel() -> ProcessMonitorViewModel {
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
}

#Preview {
    ProcessMonitorPreview()
}
