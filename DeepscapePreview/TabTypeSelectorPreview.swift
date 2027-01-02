//
//  TabTypeSelectorPreview.swift
//  DeepscapePreview
//
//  A standalone harness for how the tab type selector fits its pane
//  (`TabTypeSelectorMetrics`): sliders set the pane's size, and a toggle shows a
//  privacy window's marker.
//

import SwiftUI

struct TabTypeSelectorPreview: View {
    @State private var width: CGFloat = 300
    @State private var height: CGFloat = 300
    @State private var privacyMode = false
    @StateObject private var search = NewTabSearchModel { $0 == .app ? ["calendar", "file-browser", "notes"] : ["Website"] }

    private var metrics: TabTypeSelectorMetrics {
        TabTypeSelectorMetrics(size: CGSize(width: width, height: height), privacyMode: privacyMode)
    }

    var body: some View {
        VStack(spacing: 16) {
            Slider(value: $width, in: 80...600) { Text("Width \(Int(width))").monospacedDigit() }
            Slider(value: $height, in: 40...400) { Text("Height \(Int(height))").monospacedDigit() }
            HStack(spacing: 16) {
                Toggle("Privacy window", isOn: $privacyMode)
                Text(verbatim: "\(metrics.scale), \(metrics.columns) across, gap \(Int(metrics.buttonGap)), button \(Int(metrics.buttonWidth))")
                    .foregroundStyle(.secondary)
            }
            TabTypeSelector(
                bgColor: Color(white: 0.1),
                fgColor: .white,
                privacyMode: privacyMode,
                search: search,
                onBrowser: { print("Browser") },
                onTerminal: { print("Terminal") },
                onPick: { print($0, $1) },
                onCancelSearch: { search.close() }
            )
            .frame(width: width, height: height)
            .clipped()
            .border(.gray.opacity(0.4))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding()
        .frame(minWidth: 640, minHeight: 560)
        .preferredColorScheme(.dark)
    }
}

#Preview {
    TabTypeSelectorPreview()
}
