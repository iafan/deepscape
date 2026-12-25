//
//  TabEditSheetPreview.swift
//  DeepscapePreview
//
//  A standalone harness for `TabEditSheet`. It switches between the browser, terminal, and
//  title-only modes, in light and dark, so each mode's fields, "Use current" links, and
//  button layout can be checked without the app.
//

import SwiftUI

struct TabEditSheetPreview: View {
    @State private var scheme: ColorScheme = .dark
    @State private var mode: PreviewMode = .browser
    @State private var lastAction = "—"

    private enum PreviewMode: String, CaseIterable, Identifiable {
        case browser = "Browser", terminal = "Terminal", titleOnly = "Title only"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("TabEditSheet — tab editor")
                .font(.headline)

            HStack(spacing: 24) {
                Picker("Mode", selection: $mode) {
                    ForEach(PreviewMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 320)

                Picker("Scheme", selection: $scheme) {
                    Text("Dark").tag(ColorScheme.dark)
                    Text("Light").tag(ColorScheme.light)
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
            }

            sheet
                .id(mode)
                .background(scheme == .dark ? Color(white: 0.16) : Color(white: 1.0))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .shadow(radius: 8)

            Text("Last action: \(lastAction)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(16)
        .frame(width: 620, height: 520, alignment: .topLeading)
        .background(scheme == .dark ? Color(white: 0.1) : Color(white: 0.95))
        .environment(\.colorScheme, scheme)
    }

    private func report(_ properties: TabProperties) {
        lastAction = "title=\(properties.title) \(properties.content)"
    }

    @ViewBuilder
    private var sheet: some View {
        switch mode {
        case .browser:
            TabEditSheet(
                mode: .browser(initialURL: "https://example.com",
                               currentURL: "https://example.com/deep/path?ref=1", autoOpen: true),
                title: "My tab", currentTitle: "Example Domain",
                resolveURL: { input in URL(string: input).map { ($0, "Example") } },
                onSubmit: report
            )
        case .terminal:
            TabEditSheet(
                mode: .terminal(initialDirectory: "", defaultDirectory: "~/Projects/Deepscape",
                                currentDirectory: "~/Projects/Deepscape/app", command: "npm run dev", autorun: true),
                title: "", currentTitle: "Terminal",
                onSubmit: report
            )
        case .titleOnly:
            TabEditSheet(
                mode: .titleOnly, title: "Group", currentTitle: "Group",
                onSubmit: report
            )
        }
    }
}

#Preview {
    TabEditSheetPreview()
}
