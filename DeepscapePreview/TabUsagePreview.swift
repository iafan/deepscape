//
//  TabUsagePreview.swift
//  DeepscapePreview
//
//  A standalone harness for the "Highlight recently used tabs" indicator (`TabUsageIndicator`):
//  a slider per tab sets its tokens, and the strip shows each indicator at its share of the
//  strip's total, through the same `TabUsageIndicator.levels` the app's strip uses.
//

import SwiftUI

struct TabUsagePreview: View {
    @State private var tokens: [Double] = [420, 180, 12, 0]
    @State private var scheme: ColorScheme = .dark

    private let titles = ["Project 1", "Project 2", "Notes", "Unvisited"]

    var body: some View {
        let levels = TabUsageIndicator.levels(for: tokens.map { Int($0) })
        let fg: Color = scheme == .dark ? .white : Color(white: 0.15)
        VStack(alignment: .leading, spacing: 16) {
            Text("TabUsageIndicator — recently used tabs").font(.headline)

            Picker("Scheme", selection: $scheme) {
                Text("Dark").tag(ColorScheme.dark)
                Text("Light").tag(ColorScheme.light)
            }
            .pickerStyle(.segmented)
            .frame(width: 200)

            ForEach(TabBar.Style.allCases, id: \.self) { style in
                TabBar(
                    style: style,
                    items: titles.indices.map {
                        .init(content: .text(titles[$0]), usage: levels[$0])
                    },
                    selectedIndex: 0,
                    fgColor: fg,
                    headingColor: fg,
                    backgroundColor: scheme == .dark ? Color(white: 0.12) : Color(white: 0.92),
                    onSelect: { _ in }
                )
                .frame(height: 44)
            }

            ForEach(titles.indices, id: \.self) { i in
                HStack {
                    Text(titles[i]).frame(width: 90, alignment: .leading)
                    Slider(value: $tokens[i], in: 0...720)
                    Text("\(Int(tokens[i])) tokens")
                        .monospacedDigit()
                        .frame(width: 90, alignment: .trailing)
                }
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.92))
        .environment(\.colorScheme, scheme)
    }
}
