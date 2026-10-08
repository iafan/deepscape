//
//  HintBadgesPreview.swift
//  DeepscapePreview
//
//  A standalone harness for the dumb `HintBadgesView`: badges over mock terminal output, with
//  a field standing in for the typed letters, so filtering, the faded prefix and the edge
//  clamp can be checked without a terminal.
//

import SwiftUI

struct HintBadgesPreview: View {
    @State private var typed = ""
    @State private var scheme: ColorScheme = .dark

    private let cell = CGSize(width: 8, height: 17)
    private let lines = [
        "https://example.com/docs at the top-left edge",
        "",
        "  see ./README.md and ~/Documents/notes.txt",
        "  PR: https://github.com/org/repo/pull/42 (merged)",
        "  mailto:someone@example.com",
    ]
    /// (label, column, row) of each mock link.
    private let marks: [(String, Int, Int)] = [
        ("s", 0, 0), ("a", 6, 2), ("d", 20, 2), ("fs", 6, 3), ("fa", 2, 4),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("HintBadgesView — terminal link hints").font(.headline)

            HStack(spacing: 16) {
                Picker("Scheme", selection: $scheme) {
                    Text("Dark").tag(ColorScheme.dark)
                    Text("Light").tag(ColorScheme.light)
                }
                .pickerStyle(.segmented)
                .frame(width: 200)
                TextField("Typed letters", text: $typed)
                    .frame(width: 160)
            }

            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line.isEmpty ? " " : line)
                            .font(.system(size: 13, design: .monospaced))
                            .frame(height: cell.height, alignment: .leading)
                    }
                }
                HintBadgesView(
                    badges: marks.enumerated().map { i, mark in
                        HintBadge(id: i, label: mark.0,
                                  anchor: CGPoint(x: CGFloat(mark.1) * cell.width,
                                                  y: CGFloat(mark.2) * cell.height))
                    },
                    typed: typed.lowercased(),
                    style: HintBadgeStyle(
                        background: Color(red: 1, green: 0.85, blue: 0.2),
                        foreground: .black,
                        font: .system(size: 10, weight: .bold)))
            }
            .frame(width: 520, height: 110, alignment: .topLeading)
            .background(scheme == .dark ? Color(white: 0.1) : Color.white)

            Spacer()
        }
        .padding(16)
        .frame(width: 820, height: 460, alignment: .topLeading)
        .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.97))
        .environment(\.colorScheme, scheme)
    }
}

#Preview {
    HintBadgesPreview()
}
