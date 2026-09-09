//
//  URLBarPreview.swift
//  DeepscapePreview
//
//  A standalone harness for the predictive URL-lookup popup. It drives the dumb
//  `URLSuggestionsView` from a hardcoded `SampleURLHistoryProvider`, so the ranking and
//  presentation can be exercised without the app, its database, or a web view: type in the
//  field and watch matches re-rank (an empty field shows the most-hit sites).
//

import SwiftUI

struct URLBarPreview: View {
    /// Any object conforming to the same protocol the real SQLite-backed store uses; here a
    /// hardcoded sample, so the preview is fully self-contained.
    private let provider: URLHistoryProviding = SampleURLHistoryProvider()

    @State private var query: String = ""
    @State private var selectedIndex: Int?

    private let fg = Color.primary
    private let bg = Color(nsColor: .windowBackgroundColor)

    private var suggestions: [URLHistoryEntry] {
        provider.suggestions(for: query, limit: 8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("URL History — predictive lookup")
                .font(.headline)
            Text("Type to filter. An empty field shows the most-visited sites.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("Search or enter URL", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .light))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(fg.opacity(0.06)))
                .onChange(of: query) { _, _ in selectedIndex = nil }

            URLSuggestionsView(
                entries: suggestions,
                selectedIndex: selectedIndex,
                fg: fg,
                bg: bg,
                font: .system(size: 13, weight: .light),
                onHover: { selectedIndex = $0 },
                onSelect: { query = $0.url.absoluteString }
            )

            Spacer()
        }
        .padding(16)
        .frame(width: 420, height: 460, alignment: .topLeading)
    }
}

#Preview {
    URLBarPreview()
}
